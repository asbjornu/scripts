# frozen_string_literal: true

module MediaCompressor
  # Verifies runtime requirements for all planned conversions before starting.
  class Preflight
    def initialize(options, plans)
      @options = options
      @plans = plans
    end

    def run
      return if @plans.empty?

      Trash.require! if trash_needed?
      directories.each { |directory| Recovery.verify_directory_link_support(directory) }
    end

    private

    def trash_needed?
      @plans.any? { |plan| plan.target_signature || (!@options.keep_originals && !plan.in_place) }
    end

    def directories
      @plans.flat_map { |plan| [File.dirname(plan.source), File.dirname(plan.target)] }.uniq
    end
  end
end
