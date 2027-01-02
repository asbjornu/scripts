# frozen_string_literal: true

module MediaCompressor
  # Captures target fingerprints for selected apply plans after --limit.
  class PlanFingerprints
    def initialize(plans)
      @plans = plans
    end

    def apply
      @plans.each { |plan| fingerprint_plan(plan) }
    end

    private

    def fingerprint_plan(plan)
      return unless plan.target_signature

      same = same_file?(plan.source, plan.target)
      assign_target_fingerprint(plan, same) unless plan.target_fingerprint
      reuse_source_fingerprint(plan) if same
    rescue SystemCallError => e
      raise CommandError, "could not fingerprint target #{plan.target}: #{e.message}"
    end

    def assign_target_fingerprint(plan, same_file)
      return plan.target_fingerprint = '' unless target_signature_matches?(plan)
      return plan.target_fingerprint = '' if source_changed_before_hash?(plan, same_file)

      plan.target_metadata ||= FileMetadata.new(plan.target)

      digest, signature, stable = Recovery.fingerprint_details(plan.target, preserve_atime: true)
      return plan.target_fingerprint = '' unless stable

      plan.target_fingerprint = digest
      reuse_in_place_digest(plan, signature) if same_file
    end

    def target_signature_matches?(plan)
      current_target, current_plan = SourceState.target_signatures(plan.target)
      return false unless current_target == plan.target_signature
      return true if plan.target_plan_signature.nil? || current_plan == plan.target_plan_signature

      metadata = plan.target_metadata
      SourceState.same_content_signature?(current_plan, plan.target_plan_signature) &&
        metadata&.matches?(plan.target) == true &&
        metadata.volatile_xattrs_changed?(plan.target) == true
    end

    def source_changed_before_hash?(plan, same_file)
      return false unless same_file && plan.source_signature

      current = SourceState.signature(plan.target)
      return false if current == plan.source_signature

      !volatile_metadata_match?(plan.source_metadata, plan.target, current, plan.source_signature)
    end

    def volatile_metadata_match?(metadata, path, current, expected)
      SourceState.same_content_signature?(current, expected) &&
        metadata&.matches?(path) == true &&
        metadata.volatile_xattrs_changed?(path) == true
    end

    def reuse_in_place_digest(plan, signature)
      return unless plan.source_signature

      plan.source_fingerprint = plan.target_fingerprint
      plan.source_signature = signature
    end

    def reuse_source_fingerprint(plan)
      return if plan.source_fingerprint
      return if plan.target_fingerprint.to_s.empty?

      plan.source_fingerprint = plan.target_fingerprint
    end

    def same_file?(source, target)
      File.identical?(source, target)
    rescue SystemCallError
      false
    end
  end
end
