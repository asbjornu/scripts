# frozen_string_literal: true

module MediaCompressor
  # Validates parsed command line options.
  class ArgsValidator
    def validate(options)
      validate_directory(options)
      validate_filters(options)
      validate_jobs(options)
      validate_quality(options)
      validate_output(options)
    end

    private

    def validate_directory(options)
      path = options.directory_path
      return if path.nil?
      raise ArgumentError, "Directory not found: #{path}" unless File.directory?(path)
    end

    def validate_filters(options)
      raise ArgumentError, '--only cannot be empty.' if options.only.empty?

      unknown = options.only - Args::CATEGORIES.map(&:to_sym)
      raise ArgumentError, "Unknown category: #{unknown.join(', ')}" unless unknown.empty?
      raise ArgumentError, '--limit must be a positive integer.' if options.limit && options.limit < 1
    end

    def validate_jobs(options)
      raise ArgumentError, '--jobs must be a positive integer.' if options.jobs && options.jobs < 1
    end

    def validate_quality(options)
      validate_range('--crf', options.crf, 0, 51)
      validate_range('--image-quality', options.image_quality, 1, 100)
      validate_range('--flac-level', options.flac_level, 0, 12)
      return if options.audio_bitrate.match?(/\A\d+[kK]?\z/)

      raise ArgumentError, '--audio-bitrate must be a number, optionally suffixed with k.'
    end

    def validate_range(name, value, min, max)
      return if value.nil? || (min..max).cover?(value)

      raise ArgumentError, "#{name} must be between #{min} and #{max}."
    end

    def validate_output(options)
      return if options.report_path.nil?

      raise ArgumentError, '--report requires --apply.' unless options.apply
      raise ArgumentError, "Report path is a directory: #{options.report_path}" if File.directory?(options.report_path)
      return if File.directory?(File.dirname(options.report_path))

      raise ArgumentError, "Report directory does not exist: #{File.dirname(options.report_path)}"
    end
  end
end
