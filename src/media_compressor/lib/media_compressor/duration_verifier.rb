# frozen_string_literal: true

module MediaCompressor
  # Verifies per-track durations, falling back to packet or decoded audio data.
  class DurationVerifier
    Context = Struct.new(:plan, :temp, :source, :output, keyword_init: true)

    def initialize(probe)
      @probe = probe
    end

    def verify(source, output, kind, plan, temp)
      expected = track_durations(source, kind)
      actual = track_durations(output, kind)
      verify_count(kind, expected.length, actual.length)
      context = Context.new(plan: plan, temp: temp, source: source, output: output)
      expected.each_index do |index|
        verify_track_duration(context, kind, index, expected[index], actual[index])
      end
    end

    private

    def track_durations(info, kind)
      key = kind == :video ? :video_durations : :audio_durations
      values = info[key]
      return values if values.is_a?(Array) && !values.empty?

      count = info[:"#{kind}_streams"].to_i
      count.zero? ? [] : Array.new(count, info[:duration].to_f)
    end

    def verify_count(kind, expected, actual)
      return if expected == actual

      raise VerificationError, "expected #{expected} #{kind} streams, got #{actual}"
    end

    def verify_track_duration(context, kind, index, source_duration, output_duration)
      source_duration = source_duration.to_f
      label = "#{kind} track #{index + 1}"
      raise VerificationError, "#{label} duration unavailable for source" if source_duration <= 0

      output_duration = output_duration.to_f
      raise VerificationError, "#{label} duration missing from converted file" if output_duration <= 0
      return if duration_within_policy?(context.source, kind, index, source_duration, output_duration)
      return if alternative_duration_matches?(context, kind, index, output_duration)

      raise VerificationError,
            "#{label} duration changed from #{source_duration} to #{output_duration} seconds"
    end

    def duration_within_policy?(source, kind, index, expected, actual)
      return false unless expected.to_f.positive? && actual.to_f.positive?

      tolerance = DurationPolicy.new(source, kind, index).tolerance(expected)
      (expected.to_f - actual.to_f).abs <= tolerance
    end

    def alternative_duration_matches?(context, kind, index, output_duration)
      return true if packet_duration_matches?(context, kind, index, output_duration)
      return false unless kind == :audio

      decoded_audio_duration_matches?(context, index)
    end

    def packet_duration_matches?(context, kind, index, output_duration)
      return false unless @probe.respond_to?(:track_packet_duration)

      source_duration = alternative_duration { @probe.track_packet_duration(context.plan.source, kind, index) }
      return false unless source_duration&.positive?
      return true if duration_within_policy?(context.source, kind, index, source_duration, output_duration)

      output_duration = alternative_duration { @probe.track_packet_duration(context.temp, kind, index) }
      output_duration&.positive? && duration_within_policy?(context.source, kind, index, source_duration, output_duration)
    end

    def decoded_audio_duration_matches?(context, index)
      return false unless @probe.respond_to?(:audio_sample_count)

      source_rate = audio_rate(context.source, index)
      output_rate = audio_rate(context.output, index)
      return false unless source_rate && output_rate

      source_duration = sample_duration(context.plan.source, index, source_rate)
      output_duration = sample_duration(context.temp, index, output_rate)
      source_duration && output_duration &&
        duration_within_policy?(context.source, :audio, index, source_duration, output_duration)
    end

    def sample_duration(path, index, rate)
      count = alternative_duration { @probe.audio_sample_count(path, index) }
      count.to_f / rate if count&.positive?
    end

    def audio_rate(info, index)
      rate = Array(info[:audio_sample_rates])[index] || info[:sample_rate]
      rate.to_i.positive? ? rate.to_i : nil
    end

    def alternative_duration
      yield
    rescue StandardError
      nil
    end
  end
end
