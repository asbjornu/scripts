# frozen_string_literal: true

module MediaCompressor
  # Raised when an external command required for a conversion is missing.
  class MissingToolError < StandardError; end

  # Locates the external command line tools the converter depends on.
  module Tools
    module_function

    def find(name)
      ENV.fetch('PATH', '').split(File::PATH_SEPARATOR).each do |directory|
        candidate = File.join(directory, name)
        return candidate if File.executable?(candidate) && !File.directory?(candidate)
      end
      nil
    end

    def available?(name)
      !find(name).nil?
    end

    def required_for(options)
      tools = []
      tools << 'ffmpeg' << 'ffprobe' if options.only.include?(:video) || options.only.include?(:audio)
      tools << 'sips' if options.only.include?(:image)
      tools << 'exiftool' if options.only.include?(:image) || options.only.include?(:video)
      tools
    end

    def require!(*names)
      missing = names.reject { |name| available?(name) }
      return if missing.empty?

      raise MissingToolError, "Missing required command(s): #{missing.join(', ')}"
    end
  end
end
