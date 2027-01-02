# frozen_string_literal: true

module MediaCompressor
  # Disambiguates colliding destinations by including the source extension.
  class ConflictTargets
    def initialize(options)
      @options = options
    end

    def disambiguate(plans, inputs)
      indexes = PlanConflicts.new(plans, inputs).target_conflict_indexes(probe: @options.apply)
      return [plans, []] if indexes.empty?

      lookup = indexes.each_with_object({}) { |index, map| map[index] = true }
      kept = []
      skipped = []
      plans.each_with_index do |plan, index|
        result = lookup.key?(index) ? retarget(plan) : plan
        if result.is_a?(Skip)
          skipped << result
        else
          kept << result
        end
      end
      [kept, skipped]
    end

    private

    def retarget(plan)
      return plan if plan.in_place

      target = Paths.source_extension_target(plan.source, plan.category, plan.target)
      return excluded_skip(plan, target) if Paths.excluded_path?(target, @options.excluded_paths)
      return plan if target == plan.target
      return blocked_skip(plan, target) if Paths.target_blocked?(plan.source, target, @options.reencode)

      signature, plan_signature = SourceState.target_signatures(target)
      plan.dup.tap do |copy|
        copy.target = target
        copy.in_place = Paths.in_place?(plan.source, target)
        copy.target_signature = signature
        copy.target_plan_signature = plan_signature
        copy.target_metadata = signature && FileMetadata.new(target)
        copy.target_fingerprint = nil
      end
    rescue StandardError => e
      Skip.new(source: plan.source, reason: :planning_failed, message: e.message)
    end

    def blocked_skip(plan, target)
      Skip.new(
        source: plan.source,
        reason: :target_exists,
        message: Paths.target_message(target)
      )
    end

    def excluded_skip(plan, target)
      Skip.new(
        source: plan.source,
        reason: :excluded,
        message: "destination is explicitly excluded: #{File.basename(target)}"
      )
    end
  end
end
