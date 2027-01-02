# frozen_string_literal: true

module MediaCompressor
  # Computes frame/sample-based duration tolerances capped to the source.
  class DurationPolicy
    MAX_RELATIVE_ERROR = 0.05
    DEFAULT_FRAME_DURATION = 1.0 / 30
    DEFAULT_SAMPLE_RATE = 48_000
    AUDIO_TOLERANCE_SAMPLES = 2048

    def initialize(source, kind, index)
      @source = source
      @kind = kind
      @index = index
    end

    def tolerance(source_duration)
      base = @kind == :video ? video_tolerance : audio_tolerance
      [base, source_duration * MAX_RELATIVE_ERROR].min
    end

    private

    def video_tolerance
      frame = @source[:video_frame_durations]&.[](@index) || DEFAULT_FRAME_DURATION
      frame.to_f * 2
    end

    def audio_tolerance
      rate = @source[:audio_sample_rates]&.[](@index) || @source[:sample_rate] || DEFAULT_SAMPLE_RATE
      rate = DEFAULT_SAMPLE_RATE unless rate.to_i.positive?
      AUDIO_TOLERANCE_SAMPLES.to_f / rate.to_i
    end
  end
end
