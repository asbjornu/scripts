# frozen_string_literal: true

require_relative 'args_validator'
require_relative 'option_builder'
require_relative 'option_validator'

module MediaCompressor
  # Parsed command line options.
  Options = Struct.new(
    :directory_path,
    :apply,
    :keep_originals,
    :reencode,
    :probe,
    :only,
    :limit,
    :jobs,
    :video_codec,
    :crf,
    :preset,
    :image_quality,
    :audio_bitrate,
    :flac_level,
    :photos_libraries,
    :excluded_paths,
    :verbose,
    :report_path,
    keyword_init: true
  )

  # Parses and validates the command line.
  class Args
    VIDEO_CODECS = %w[hevc h264].freeze
    PRESETS = %w[
      ultrafast superfast veryfast faster fast medium slow slower veryslow
      placebo
    ].freeze
    CATEGORIES = %w[video audio image].freeze

    class << self
      def parse(argv, stdin: $stdin)
        OptionValidator.new.validate!(argv)
        options = defaults
        parse_arguments(OptionBuilder.build(options), argv, options, stdin)
        ArgsValidator.new.validate(options)
        options
      rescue OptionParser::ParseError => e
        raise ArgumentError, e.message
      end

      def help
        OptionBuilder.build(defaults).to_s
      end

      def usage
        <<~USAGE
          Compresses media files inside a directory recursively into more
          space efficient formats and moves originals to the macOS Trash when
          the result is smaller. Restore originals manually from Trash.

          Videos are transcoded to MP4 (HEVC by default) and compatible audio
          is copied; H.264 video with compatible audio is left untouched unless
          --reencode is given. Incompatible lossless audio is encoded to ALAC and other
          incompatible audio to AAC. WAV/AIFF/CAF audio is encoded to FLAC and
          JPEG/PNG/TIFF/BMP images are converted to HEIC. Files inside an Apple
          Photos library are never touched. RAW images and already-compressed
          formats are left untouched. Existing originals are converted even
          when a converted output already exists; standalone converted outputs
          are only re-encoded with --reencode. Pass --probe during a dry run
          to check codecs and streams without changing files. Use --exclude
          PATH to skip a file or subfolder. macOS package directories are left
          untouched. File dates, permissions, extended attributes and
          media metadata (EXIF/XMP, tags, chapters) are kept.
          Progress is shown in place during scanning, planning and conversion.
          By default --jobs is automatic: worker counts are sized from the CPU
          count minus two, with video workers capped at one per four available
          cores. Encoder libraries such as x265 may use their own extra threads.

          Usage:
            compress.rb [options] <directory>
            compress.rb [options] < file-list.txt

          Arguments:
            <directory>  Directory to scan recursively for files to compress.
                         When omitted, one file path per line is read from
                         standard input.

          Run with --help for the full option list.
        USAGE
      end

      private

      def defaults
        Options.new(
          apply: false,
          keep_originals: false,
          reencode: false,
          probe: false,
          only: CATEGORIES.map(&:to_sym),
          jobs: nil,
          video_codec: 'hevc',
          crf: nil,
          preset: 'medium',
          image_quality: 85,
          audio_bitrate: '192k',
          flac_level: 8,
          photos_libraries: [],
          excluded_paths: [],
          verbose: false
        )
      end

      def parse_arguments(parser, argv, options, stdin)
        remaining = parser.parse(argv.dup)
        if remaining.empty?
          raise ArgumentError, 'Missing directory.' if stdin.tty?

          options.directory_path = nil
          return
        end
        raise ArgumentError, "Unrecognized arguments: #{remaining.drop(1).join(' ')}" if remaining.length > 1

        options.directory_path = File.expand_path(remaining.first)
      end
    end
  end
end
