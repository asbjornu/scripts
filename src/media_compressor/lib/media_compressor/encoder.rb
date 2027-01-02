# frozen_string_literal: true

module MediaCompressor
  # Builds the ffmpeg, sips and exiftool conversion commands.
  class Encoder
    include VideoEncoder

    def initialize(options, probe, paths, log: nil, tracker: ProcessTracker.new)
      @options = options
      @probe = probe
      @ffmpeg = paths[:ffmpeg]
      @sips = paths[:sips]
      @exiftool = ExifTool.new(paths[:exiftool], subprocess: SubprocessRunner.new(tracker))
      @runner = CommandRunner.new(log: log, verbose: options.verbose, tracker: tracker)
      @pcm_fallback = PcmFallback.new(probe)
      @video_fallback = VideoFallback.new
    end

    def encode(plan, temp, progress = nil)
      case plan.kind
      when :audio then encode_audio(plan, temp, progress)
      when :image then encode_image(plan, temp, progress)
      else encode_video(plan, temp, progress)
      end
    end

    def request_cancel
      @runner.request_cancel
    end

    def finish_cancel
      @runner.finish_cancel
    end

    def cancel
      @runner.cancel
    end

    private

    def encode_audio(plan, temp, progress)
      info = @probe.audio(plan.source)
      WavRepair.with_source(plan.source) do |source|
        encode_audio_source(plan, source, temp, info, progress)
      end
    end

    def encode_audio_source(plan, source, temp, info, progress)
      @runner.run_ffmpeg(audio_command(source, temp, true), info[:duration], progress, :encoding, 'encoding')
    rescue CommandError => e
      details = @pcm_fallback.recover(plan.source, info, e.message)
      raise unless details

      @runner.run_ffmpeg(audio_command(source, temp, false), info[:duration], progress, :encoding,
                         'encoding', &@pcm_fallback.validator(details))
    end

    def audio_command(source, temp, strict)
      ffmpeg_base(strict: strict) + ['-i', source, '-map', '0:a:0', '-vn', '-map_metadata', '0',
                                     '-c:a', 'flac', '-compression_level', @options.flac_level.to_s, temp]
    end

    def encode_image(plan, temp, progress)
      progress&.call(:converting, nil, 'converting')
      @runner.run([
                    @sips,
                    '-s', 'format', 'heic',
                    '-s', 'formatOptions', @options.image_quality.to_s,
                    plan.source,
                    '--out', temp
                  ])
      progress&.call(:metadata, nil, 'metadata')
      @exiftool.copy_image(plan.source, temp)
    end

    def ffmpeg_base(strict: true)
      base = [@ffmpeg, '-hide_banner', '-loglevel', 'error', '-nostdin', '-y']
      base + (strict ? ['-xerror'] : []) + ['-err_detect', 'explode', '-progress', 'pipe:1']
    end
  end
end
