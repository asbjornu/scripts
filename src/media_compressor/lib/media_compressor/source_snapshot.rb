# frozen_string_literal: true

module MediaCompressor
  # Captures a source baseline and validates it against the plan before encoding.
  class SourceSnapshot
    def initialize(plan, options)
      @plan = plan
      @options = options
    end

    def validate_plan!
      ensure_plan_matches_source!
    end

    def capture
      source = {
        state: SourceState.new(@plan.source),
        signature: SourceState.target_signature(@plan.source)
      }
      source[:fingerprint] = source_fingerprint if dispose_source?
      source
    end

    def ensure_matches!(source)
      ensure_plan_matches_source!
      ensure_source_unchanged!(source[:state])
    end

    private

    def dispose_source?
      !@options.keep_originals && !@plan.in_place
    end

    def source_fingerprint
      fingerprint = @plan.source_fingerprint
      fingerprint = Recovery.fingerprint(@plan.source) if fingerprint.to_s.empty?
      raise CommandError, "source changed during conversion: #{@plan.source}" if fingerprint.to_s.empty?

      fingerprint
    end

    def ensure_plan_matches_source!
      raise CommandError, "source changed during conversion: #{@plan.source}" unless
        DirectoryAncestry.valid?(@plan.source, @plan.source_ancestry)

      expected = @plan.source_signature
      return if expected.nil?

      current = SourceState.signature(@plan.source)
      return if current == expected
      return if volatile_ctime_change?(current, expected)

      raise CommandError, "source changed since planning: #{@plan.source}"
    end

    def ensure_source_unchanged!(source_state)
      current = SourceState.signature(@plan.source)
      return if current == source_state.signature
      return if volatile_ctime_change?(current, source_state.signature)

      raise CommandError, "source changed during conversion: #{@plan.source}"
    end

    def volatile_ctime_change?(current, previous)
      metadata = @plan.source_metadata
      SourceState.same_content_signature?(current, previous) &&
        metadata&.matches?(@plan.source) == true &&
        metadata.volatile_xattrs_changed?(@plan.source) == true
    end
  end
end
