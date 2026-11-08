# frozen_string_literal: true

module MediaCompressor
  # Copies embedded metadata that the primary encoder does not preserve.
  class ExifTool
    def initialize(path, subprocess: SubprocessRunner.new)
      @path = path
      @subprocess = subprocess
    end

    def copy_image(source, target)
      run([
            '-overwrite_original',
            '-TagsFromFile', source,
            '-all:all',
            '-unsafe',
            '-m',
            target
          ])
    end

    def cleanup_video(source, target)
      return unless source_creation_time(source).nil?

      run([
            '-overwrite_original',
            '-Keys:CreationTime=',
            '-m',
            target
          ])
    end

    private

    def source_creation_time(source)
      value = output(['-s3', '-Keys:CreationTime', source]).strip
      value.empty? ? nil : value
    end

    def run(arguments)
      output(arguments)
      nil
    end

    def output(arguments)
      stdout, stderr, status = @subprocess.capture3([@path, *arguments])
      message = TerminalText.scrub(stderr).strip.gsub(/\s+/, ' ')
      raise CommandError, "exiftool failed: #{message}" unless status.success?

      stdout
    rescue SystemCallError => e
      raise CommandError, "exiftool failed: #{e.message}"
    end
  end
end
