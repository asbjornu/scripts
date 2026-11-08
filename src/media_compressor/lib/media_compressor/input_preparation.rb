# frozen_string_literal: true

module MediaCompressor
  # Loads inputs and builds plans while showing activity progress.
  class InputPreparation
    def initialize(options, stdin: $stdin, io: $stdout, style: nil)
      @options = options
      @stdin = stdin
      @io = io
      @style = style
    end

    def inputs
      activity = ActivityDisplay.new(io: @io, style: @style)
      begin
        paths, discovered = read_inputs(activity)
        metadata = capture_metadata(paths, activity)
        [paths, discovered, metadata]
      ensure
        activity.finish
      end
    end

    def plan(paths, discovered, metadata, probe)
      activity = ActivityDisplay.new(io: @io, style: @style)
      begin
        activity.update("Planning: 0/#{format_count(paths.length)} files")
        plan_paths(paths, discovered, metadata, probe, activity)
      ensure
        activity.finish
      end
    end

    private

    def plan_paths(paths, discovered, metadata, probe, activity)
      stage = ->(text) { activity.update(text) }
      Planner.new(@options, probe: probe, metadata: metadata).plan(
        paths, discovered: discovered, stage: stage
      ) do |done, total|
        activity.update("Planning: #{format_count(done)}/#{format_count(total)} files")
      end
    end

    def capture_metadata(paths, activity)
      return FileMetadata.capture(paths, @options) unless @options.apply

      activity.update("Reading metadata: 0/#{format_count(paths.length)} files")
      FileMetadata.capture(paths, @options) do |done, total|
        activity.update("Reading metadata: #{format_count(done)}/#{format_count(total)} files")
      end
    end

    def read_inputs(activity)
      return scan_directory(activity) unless @options.directory_path.nil?

      activity.update('Reading file list')
      paths = PathStream.read(@stdin)
      return [paths, false] unless paths.empty?

      raise ArgumentError, 'Missing directory. Provide a directory or pipe file paths on standard input.'
    end

    def scan_directory(activity)
      paths = Paths.with_case_sensitivity_cache(probe: @options.apply) do
        DirectoryScanner.scan(
          @options.directory_path,
          photos_libraries: @options.photos_libraries,
          excluded_paths: @options.excluded_paths
        ) do |files, directories|
          activity.update("Scanning: #{format_count(files)} files, #{format_count(directories)} directories")
        end
      end
      [paths, true]
    end

    def format_count(count)
      count.to_s.reverse.gsub(/(\d{3})(?=\d)/, '\\1,').reverse
    end
  end
end
