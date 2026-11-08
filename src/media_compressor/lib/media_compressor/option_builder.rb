# frozen_string_literal: true

require 'optparse'

module MediaCompressor
  # Builds the OptionParser used by Args.
  module OptionBuilder
    module_function

    def build(options)
      OptionParser.new do |opts|
        opts.banner = Args.usage
        opts.separator ''
        opts.separator 'Options:'
        add_mode_options(opts, options)
        add_format_options(opts, options)
        add_quality_options(opts, options)
        add_other_options(opts, options)
        add_examples(opts)
      end
    end

    def add_mode_options(opts, options)
      opts.on('--apply', 'Convert files and move originals to Trash after verification. Restore manually.') do
        options.apply = true
      end
      opts.on('--dry-run', 'Only print the planned conversions (default).') { options.apply = false }
      opts.on('--keep-originals', 'Keep the original file after a successful conversion.') do
        options.keep_originals = true
      end
      opts.on('--reencode', 'Re-encode existing outputs and videos already in the target codec.') do
        options.reencode = true
      end
      opts.on('--probe', 'Probe media codecs and streams during a dry run.') { options.probe = true }
      opts.on('--only TYPES', Array, 'Comma separated categories: video, audio, image. Default: all.') do |types|
        options.only = types.map { |type| type.downcase.to_sym }
      end
      opts.on('--limit N', Integer, 'Process at most N planned conversions.') do |limit|
        options.limit = limit
      end
      opts.on('--jobs N', Integer, 'Max concurrent files or planning workers. Default: auto (CPU heuristic; encoders may add threads).') do |jobs|
        options.jobs = jobs
      end
    end

    def add_format_options(opts, options)
      opts.on('--video-codec CODEC', Args::VIDEO_CODECS, 'Video codec for MP4: hevc (default) or h264.') do |codec|
        options.video_codec = codec
      end
      opts.on('--preset NAME', Args::PRESETS, 'x264/x265 encoding preset. Default: medium.') do |preset|
        options.preset = preset
      end
      opts.on('--audio-bitrate RATE', 'Bitrate for audio that must be re-encoded. Default: 192k.') do |rate|
        options.audio_bitrate = rate
      end
      opts.on('--image-quality N', Integer, 'HEIC quality from 1 to 100. Default: 85.') do |quality|
        options.image_quality = quality
      end
      opts.on('--flac-level N', Integer, 'FLAC compression level from 0 to 12. Default: 8.') do |level|
        options.flac_level = level
      end
    end

    def add_quality_options(opts, options)
      opts.on('--crf N', Integer, 'Video CRF. Default: 24 for HEVC, 23 for H.264.') do |crf|
        options.crf = crf
      end
    end

    def add_other_options(opts, options)
      opts.on('--photos-library PATH', 'Extra Apple Photos library to exclude. Repeatable.') do |path|
        options.photos_libraries << File.expand_path(path)
      end
      opts.on('--exclude PATH', 'Exclude a file or directory from scanning. Repeatable.') { |path| options.excluded_paths << File.expand_path(path) }
      opts.on('--report PATH', 'Write a JSON report. Requires --apply.') do |path|
        options.report_path = File.expand_path(path)
      end
      opts.on('-v', '--verbose', 'Print skipped files, commands and probe details.') do
        options.verbose = true
      end
      add_help_options(opts)
    end

    def add_help_options(opts)
      opts.on('-h', '--help', 'Show this help.') do
        puts opts
        exit 0
      end
      opts.on('--version', 'Show the version.') do
        puts MediaCompressor::VERSION
        exit 0
      end
    end

    def add_examples(opts)
      opts.separator ''
      opts.separator 'Examples:'
      opts.separator '  # Preview what would happen:'
      opts.separator '  compress.rb ~/Pictures'
      opts.separator ''
      opts.separator '  # Convert and move originals to the Trash:'
      opts.separator '  compress.rb --apply ~/Pictures'
      opts.separator ''
      opts.separator '  # Only process videos and keep the originals:'
      opts.separator '  compress.rb --apply --only video --keep-originals ~/Pictures'
      opts.separator ''
      opts.separator '  # Re-encode files whose converted output already exists:'
      opts.separator '  compress.rb --apply --reencode ~/Pictures'
      opts.separator ''
      opts.separator '  # Convert four files concurrently with parallel progress lines:'
      opts.separator '  compress.rb --apply --jobs 4 ~/Pictures'
      opts.separator '  # Compress a list of files piped on standard input:'
      opts.separator '  cat duplicates.txt | compress.rb --apply'
    end
  end
end
