# frozen_string_literal: true

module MediaCompressor
  # Builds and runs video conversion commands.
  module VideoEncoder
    RetryFailure = Struct.new(:info, :error, :max_fraction, keyword_init: true)

    private

    def encode_video(plan, temp, progress)
      info = @probe.video(plan.source)
      max_fraction = 0.0
      tracker = lambda do |phase, fraction, detail|
        max_fraction = [max_fraction, fraction].max if fraction
        progress&.call(phase, fraction, detail)
      end
      run_video(plan, temp, tracker, info, :strict)
    rescue CommandError => e
      retry_video(plan, temp, progress, RetryFailure.new(info: info, error: e, max_fraction: max_fraction))
    end

    def retry_video(plan, temp, progress, failure)
      info = failure.info
      if @video_fallback.non_monotonic_dts?(failure.error.message)
        raise unless @video_fallback.resample_audio?(info)

        return run_video(plan, temp, progress, info, :resample)
      end
      unless @video_fallback.corrupt_packet?(failure.error.message) &&
             @video_fallback.tail_failure?(info, failure.max_fraction)
        raise failure.error
      end

      run_video(plan, temp, progress, info, :lenient)
    end

    def run_video(plan, temp, progress, info, mode)
      command = ffmpeg_base(strict: mode != :lenient) + ['-i', plan.source]
      command += ['-map', '0:V:0', '-map', '0:a?', '-map_metadata', '0', '-map_chapters', '0']
      command += video_args(plan, info)
      command += audio_args(info[:audio_codecs], resample: mode == :resample)
      command += ['-movflags', '+faststart+use_metadata_tags', temp]
      phase = plan.kind == :video_remux ? :remuxing : :encoding
      validator = mode == :lenient ? @video_fallback.stderr_validator : nil
      @runner.run_ffmpeg(command, info[:duration], progress, phase, phase.to_s, &validator)
      progress&.call(:metadata, nil, 'metadata')
      @exiftool.cleanup_video(plan.source, temp)
    end

    def video_args(plan, info)
      return remux_args(info) if plan.kind == :video_remux

      if @options.video_codec == 'hevc'
        hevc_args(info)
      else
        h264_args(info)
      end
    end

    def h264_args(info)
      raise CommandError, 'H.264 output cannot preserve the source bit depth' if
        VideoPixelFormats.deeper_than_eight_bit?(info[:video_pix_fmts])

      ['-c:v', 'libx264', '-crf', crf.to_s, '-preset', @options.preset, '-pix_fmt', 'yuv420p']
    end

    def hevc_args(info)
      pix_fmt = VideoPixelFormats.hevc_pix_fmt(info[:video_pix_fmts])
      raise CommandError, 'HEVC output cannot preserve the source bit depth' unless pix_fmt

      ['-c:v', 'libx265', '-crf', crf.to_s, '-preset', @options.preset,
       '-pix_fmt', pix_fmt, '-tag:v', 'hvc1']
    end

    def remux_args(info)
      ['-c:v', 'copy'] + (info[:video_codec] == 'hevc' ? ['-tag:v', 'hvc1'] : [])
    end

    def audio_args(codecs, resample: false)
      codecs.each_with_index.flat_map do |codec, index|
        audio_stream_args(Formats.audio_mode_for(codec), index, resample: resample)
      end
    end

    def audio_stream_args(mode, index, resample: false)
      codec_option = "-c:a:#{index}"
      args = case mode
             when :copy then [codec_option, 'copy']
             when :alac then [codec_option, 'alac']
             else [codec_option, 'aac', "-b:a:#{index}", @options.audio_bitrate]
             end
      args += ["-filter:a:#{index}", 'aresample=async=1'] if resample && mode == :aac
      args
    end

    def crf
      @options.crf || (@options.video_codec == 'hevc' ? 24 : 23)
    end
  end
end
