# frozen_string_literal: true

module MediaCompressor
  # Raised when a converted file does not look like a valid replacement.
  class VerificationError < StandardError; end

  # Verifies a converted file before the original is replaced.
  class Verifier
    def initialize(options, probe)
      @options = options
      @probe = probe
      @precision = AudioPrecision.new
      @video_output = VideoOutputCheck.new(options.video_codec)
      @image_verifier = ImageVerifier.new(probe)
      @durations = DurationVerifier.new(probe)
    end

    def verify(plan, temp)
      case plan.kind
      when :audio then verify_audio(plan, temp)
      when :image then @image_verifier.verify(plan, temp)
      else verify_video(plan, temp)
      end
    end

    private

    def verify_video(plan, temp)
      source = @probe.video(plan.source)
      output = @probe.video(temp)
      verify_video_codec(plan, source, output)
      @video_output.verify(plan, source, output)
      verify_track_counts(source, output)
      verify_audio_streams(source, output)
      transparent = Formats.video_transparent?(source)
      raise VerificationError, 'video transparency was lost' if transparent && !Formats.video_transparent?(output)

      @precision.verify_video(source, output)
      @durations.verify(source, output, :video, plan, temp)
      @durations.verify(source, output, :audio, plan, temp)
    end

    def verify_video_codec(plan, source, output)
      expected = plan.kind == :video_remux ? source[:video_codec] : @options.video_codec
      return if output[:video_codec] == expected

      raise VerificationError, "expected video codec #{expected}, got #{output[:video_codec].inspect}"
    end

    def verify_track_counts(source, output)
      verify_count(:video, source[:video_streams].to_i, output[:video_streams].to_i)
      verify_count(:audio, source[:audio_streams].to_i, output[:audio_streams].to_i)
    end

    def verify_count(kind, expected, actual)
      return if expected == actual

      raise VerificationError, "expected #{expected} #{kind} streams, got #{actual}"
    end

    def verify_audio_streams(source, output)
      expected = Formats.audio_output_codecs(source[:audio_codecs])
      return if output[:audio_codecs] == expected

      raise VerificationError, "expected audio streams #{expected.inspect}, got #{output[:audio_codecs].inspect}"
    end

    def verify_audio(plan, temp)
      source = @probe.audio(plan.source)
      output = @probe.audio(temp)
      raise VerificationError, "expected FLAC audio output, got #{output[:audio_codecs].inspect}" unless output[:audio_codecs] == %w[flac]
      raise VerificationError, "expected one audio stream, got #{output[:audio_streams]}" unless output[:audio_streams] == 1
      raise VerificationError, 'sample rate or channel count changed' unless output[:sample_rate] == source[:sample_rate] && output[:channels] == source[:channels]
      raise VerificationError, 'audio channel layout changed' unless AudioLayout.same?(source[:channel_layout], output[:channel_layout])

      @precision.verify_audio(source, output)
      @durations.verify(source, output, :audio, plan, temp)
    end
  end
end
