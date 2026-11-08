# frozen_string_literal: true

module MediaCompressor
  # Validates recoverable video retry conditions and diagnostics.
  class VideoFallback
    CORRUPT_PACKET = /corrupt input packet in stream \d+/.freeze
    NON_MONOTONIC_DTS = /Non-monotonic DTS/.freeze

    def corrupt_packet?(message)
      CORRUPT_PACKET.match?(message)
    end

    def non_monotonic_dts?(message)
      NON_MONOTONIC_DTS.match?(message)
    end

    def resample_audio?(info)
      Array(info[:audio_codecs]).any? { |codec| Formats.audio_mode_for(codec) == :aac }
    end

    def tail_failure?(info, max_fraction)
      duration = info[:duration].to_f
      frame = Array(info[:video_frame_durations]).first.to_f
      frame = DurationPolicy::DEFAULT_FRAME_DURATION unless frame.positive?
      return false unless duration.positive? && max_fraction.to_f.positive?

      duration * (1.0 - max_fraction.to_f) <= frame * 3
    end

    def stderr_validator
      lambda do |stderr|
        stderr.lines.map(&:strip).reject(&:empty?).all? { |line| allowed_diagnostic?(line) }
      end
    end

    private

    def allowed_diagnostic?(line)
      [
        /\] ac-tex damaged at \d+ \d+\z/,
        /\] Warning MVs not available\z/,
        /\] Error submitting packet to decoder: Invalid data found when processing input\z/,
        /\] Error processing packet in decoder: Invalid data found when processing input\z/,
        /\] concealing \d+ (?:DC|AC) coefficients?/,
        /\] corrupt input packet in stream \d+\z/
      ].any? { |pattern| pattern.match?(line) }
    end
  end
end
