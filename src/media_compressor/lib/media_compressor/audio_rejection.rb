# frozen_string_literal: true

module MediaCompressor
  # Rejects audio streams that cannot be stored losslessly in FLAC.
  class AudioRejection
    MIN_SAMPLES = 16

    def initialize(path, info)
      @path = path
      @info = info
    end

    def call
      rejection = stream_rejection
      return rejection if rejection
      return skip(:too_short, 'audio is too short to encode as FLAC') if too_short?
      return pcm_rejection if pcm_unsupported?

      nil
    end

    private

    def stream_rejection
      return skip(:no_audio_stream, 'no audio stream found') if @info[:audio_streams].zero?
      return skip(:multiple_audio_streams, 'multiple audio streams cannot be stored in FLAC') if @info[:audio_streams] > 1
      return skip(:unsupported_audio, 'audio codec is not supported') if unsupported_audio_codec?
      return skip(:attached_picture, 'embedded artwork is not preserved') if @info[:attached_pictures].to_i.positive?
      return skip(:unsupported_streams, 'attachment or data streams are not preserved') if
        @info[:unsupported_streams].to_i.positive?

      nil
    end

    def unsupported_audio_codec?
      Formats.missing_audio_codec?(@info[:audio_codecs])
    end

    def too_short?
      rate = @info[:sample_rate].to_i
      duration = Array(@info[:audio_durations]).first || @info[:duration]
      return false if rate <= 0 || duration.nil?

      duration.to_f * rate < MIN_SAMPLES
    end

    def pcm_unsupported?
      float_pcm? || pcm32? || pcm64?
    end

    def pcm_rejection
      return skip(:float_pcm, 'floating-point PCM cannot be stored losslessly in FLAC') if float_pcm?
      return skip(:pcm32, '32-bit PCM cannot be stored losslessly in FLAC') if pcm32?

      skip(:pcm64, '64-bit PCM cannot be stored losslessly in FLAC')
    end

    def float_pcm?
      @info[:audio_codecs].any? { |codec| Formats.float_pcm?(codec) }
    end

    def pcm32?
      @info[:audio_codecs].any? { |codec| Formats.pcm32?(codec) }
    end

    def pcm64?
      @info[:audio_codecs].any? { |codec| Formats.pcm64?(codec) }
    end

    def skip(reason, message)
      Skip.new(source: @path, reason: reason, message: message)
    end
  end
end
