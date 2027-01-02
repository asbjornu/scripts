# frozen_string_literal: true

module MediaCompressor
  # Rejects abbreviated and unrecognized parameters before OptionParser gets
  # a chance to accept prefixes such as --app for --apply.
  class OptionValidator
    LONG_FLAGS = %w[
      --apply --dry-run --keep-originals --reencode --probe --verbose --help --version
    ].freeze

    LONG_VALUES = %w[
      --only --limit --jobs --video-codec --preset --audio-bitrate
      --image-quality --flac-level --crf --photos-library --exclude --report
    ].freeze

    SHORT_FLAGS = %w[-v -h].freeze

    def validate!(argv)
      remaining = argv.dup
      until remaining.empty?
        token = remaining.shift
        break if token == '--'
        next unless option?(token)

        check_option(token, remaining)
      end
    end

    private

    def option?(token)
      token.start_with?('-') && token != '-'
    end

    def check_option(token, remaining)
      return if SHORT_FLAGS.include?(token)
      raise ArgumentError, "unrecognized option: #{token}" unless token.start_with?('--')

      check_long_option(token, remaining)
    end

    def check_long_option(token, remaining)
      name, value = token.split('=', 2)
      return if LONG_FLAGS.include?(name)

      if LONG_VALUES.include?(name)
        remaining.shift if value.nil?
        return
      end

      raise ArgumentError, "unrecognized option: #{name}"
    end
  end
end
