# frozen_string_literal: true

module MediaCompressor
  # Detects plans whose sources or destinations overlap.
  class PlanConflicts
    def initialize(plans, inputs = [])
      @plans = plans
      @inputs = inputs
    end

    def resolve(probe: true)
      return [[], []] if @plans.empty?

      with_conflict_context(probe) do
        conflicts = conflicting_indexes
        kept = []
        skipped = []
        @plans.each_with_index do |plan, index|
          if conflicts.key?(index)
            skipped << conflict_skip(plan)
          else
            kept << plan
          end
        end
        [kept, skipped]
      end
    end

    def target_conflict_indexes(probe: true)
      return [] if @plans.empty?

      with_conflict_context(probe) { target_conflicting_indexes }
    end

    private

    def with_conflict_context(probe)
      Paths.with_case_sensitivity_cache(probe: probe) do
        build_input_index
        yield
      end
    end

    def build_input_index
      @target_names = {}
      @full_input_scan = false
      @identity_cache = {}
      @plans.each { |plan| note_target(plan) }
      @input_paths = Hash.new { |hash, key| hash[key] = [] }
      @inputs.each do |path|
        next unless @full_input_scan || candidate_input?(path)

        @input_paths[identity(path)] << path
      end
    end

    def note_target(plan)
      @target_names[Paths.normalized_name(File.basename(plan.target), true)] = true
      @full_input_scan ||= File.stat(plan.target).nlink > 1
    rescue SystemCallError
      nil
    end

    def candidate_input?(path)
      @target_names.key?(Paths.normalized_name(File.basename(path), true))
    end

    def identity(path)
      @identity_cache[path] ||= Paths.identity(path)
    end

    def target_conflicting_indexes
      owners = plan_owners
      indexes = []
      @plans.each_with_index do |plan, index|
        indexes << index if owners[identity(plan.target)].uniq.length > 1
        indexes << index if overwrites_listed_input?(plan)
      end
      indexes.uniq
    end

    def plan_owners
      owners = Hash.new { |hash, key| hash[key] = [] }
      @plans.each_with_index do |plan, index|
        owners[identity(plan.source)] << index
        owners[identity(plan.target)] << index
      end
      owners
    end

    def conflicting_indexes
      conflicts = overlapping_plan_indexes.each_with_object({}) { |index, map| map[index] = true }
      @plans.each_with_index do |plan, index|
        next if conflicts.key?(index)

        conflicts[index] = true if overwrites_listed_input?(plan)
      end
      conflicts
    end

    def overlapping_plan_indexes
      plan_owners.values.select { |indices| indices.uniq.length > 1 }.flatten.uniq
    end

    def overwrites_listed_input?(plan)
      listed_paths = @input_paths[identity(plan.target)]
      listed_paths.any? { |path| !same_directory_entry?(path, plan.source) }
    end

    def same_directory_entry?(left, right)
      Paths.resolved_path(left) == Paths.resolved_path(right)
    end

    def conflict_skip(plan)
      Skip.new(
        source: plan.source,
        reason: :conflicting_target,
        message: "conflicting destination: #{File.basename(plan.target)}"
      )
    end
  end
end
