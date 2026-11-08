# frozen_string_literal: true

module MediaCompressor
  # Resolves planned results, target conflicts, and suppressed discovered outputs.
  class PlanResultResolver
    def initialize(options, discovery)
      @options = options
      @discovery = discovery
      @conflict_targets = ConflictTargets.new(options)
    end

    def resolve(paths, raw_results, discovered, stage: nil)
      @paths = paths
      @raw_results = raw_results
      @stage = stage
      @stage&.call('Resolving discovered outputs') if discovered
      @results = suppressed_results(raw_results, discovered)
      plans, skips, conflicts = resolve_results(discovered)
      return [plans, skips + conflicts] unless discovered

      reconsider_suppressed(plans, skips, conflicts)
    end

    private

    def suppressed_results(raw_results, discovered)
      return raw_results unless discovered

      @discovery.suppress_results(@paths, raw_results)
    end

    def resolve_results(discovered)
      plans, skips = @results.partition { |result| !result.is_a?(Skip) }
      inputs = @discovery.conflict_inputs(@paths, skips, discovered)
      kept, conflicts = resolve_plans(plans, inputs)
      [kept, skips, conflicts]
    end

    def reconsider_suppressed(plans, _skips, conflicts)
      loop do
        restored = restore_unreplaced(plans)
        break if restored.empty?

        remaining = @results.select { |result| result.is_a?(Skip) }
        inputs = @discovery.conflict_inputs(@paths, remaining + conflicts, true)
        plans, new_conflicts = resolve_plans(plans + restored, inputs)
        conflicts += new_conflicts
      end
      remaining = @results.select { |result| result.is_a?(Skip) }
      [plans, remaining + conflicts]
    end

    def resolve_plans(plans, inputs)
      @stage&.call("Checking plan conflicts: #{plans.length} plans")
      plans, skipped = @conflict_targets.disambiguate(plans, inputs)
      kept, conflicts = PlanConflicts.new(plans, inputs).resolve(probe: @options.apply)
      [kept, skipped + conflicts]
    end

    def restore_unreplaced(plans)
      restored = []
      Paths.with_case_sensitivity_cache(probe: @options.apply) do
        claimed = claimed_targets(plans)
        @paths.each_with_index do |path, index|
          next unless suppressed_result?(@raw_results[index], @results[index])
          next if claimed.key?(Paths.entry_identity(path))

          raw_result = @raw_results[index]
          @results[index] = raw_result
          restored << raw_result if raw_result.is_a?(Plan)
        end
      end
      restored
    end

    def claimed_targets(plans)
      plans.each_with_object({}) do |plan, keys|
        keys[Paths.entry_identity(plan.target)] = true
      end
    end

    def suppressed_result?(raw_result, result)
      result.is_a?(Skip) && result.reason == :already_compressed &&
        result.message == DiscoveredOutputs::CONVERTED_OUTPUT_MESSAGE &&
        !raw_result.equal?(result)
    end
  end
end
