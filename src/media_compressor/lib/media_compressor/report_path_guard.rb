# frozen_string_literal: true

module MediaCompressor
  # Rejects a report path that aliases any input or possible output file.
  class ReportPathGuard
    def initialize(options, paths, plans, discovered: !options.directory_path.nil?)
      @options = options
      @paths = paths
      @plans = plans
      @discovered = discovered
    end

    def validate!
      return if @options.report_path.nil?
      raise ArgumentError, "Report path is inside a protected Photos library: #{@options.report_path}" if
        Paths.photos_library?(@options.report_path, Array(@options.photos_libraries))
      raise ArgumentError, "Report path is inside a protected project package: #{@options.report_path}" if
        Paths.project_package?(@options.report_path)

      Paths.with_case_sensitivity_cache(probe: @options.apply) do
        return unless protected_paths.compact.any? { |path| same_file?(path, @options.report_path) }
      end
      raise ArgumentError, "Report path conflicts with an input or output file: #{@options.report_path}"
    end

    private

    def protected_paths
      paths = guarded_paths
      outputs = paths.flat_map { |path| potential_outputs(path) }
      [@options.directory_path] + paths + @plans.flat_map { |plan| [plan.source, plan.target] } + outputs
    end

    def guarded_paths
      return @paths unless @discovered && @options.report_path

      @paths.reject { |path| ignored_discovered_report?(path) }
    end

    def ignored_discovered_report?(path)
      Formats.category(path).nil? && same_file?(path, @options.report_path)
    end

    def same_file?(left, right)
      Paths.same_file?(left, right)
    end

    def potential_outputs(path)
      category = Formats.category(path)
      return [] unless %i[video audio image].include?(category)

      [Paths.output_target(path, category), Paths.compressed_target(path)]
    end
  end
end
