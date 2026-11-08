# frozen_string_literal: true

module MediaCompressor
  # Verifies lossless audio conversions preserve effective bit depth.
  class AudioPrecision
    def verify_video(source, output)
      verify_video_parameters(source, output)
      expected = Formats.audio_output_codecs(source[:audio_codecs])
      source_depths = source[:audio_bit_depths] || []
      output_depths = output[:audio_bit_depths] || []
      expected.each_with_index do |codec, index|
        next unless codec == 'alac'

        verify_alac_depth(index, source_depths[index], output_depths[index])
      end
    end

    def verify_audio(source, output)
      source_depth = (source[:audio_bit_depths] || []).first.to_i
      return if source_depth <= 0

      output_depth = (output[:audio_bit_depths] || []).first.to_i
      raise VerificationError, 'audio track 1 bit depth unavailable' if output_depth <= 0
      return if output_depth >= source_depth

      raise VerificationError, "audio track 1 precision lost: #{source_depth}-bit to #{output_depth}-bit"
    end

    private

    def verify_video_parameters(source, output)
      verify_parameter(source, output, :audio_sample_rates, 'sample rate')
      verify_parameter(source, output, :audio_channels, 'channel count')
      verify_channel_layouts(source, output)
    end

    def verify_channel_layouts(source, output)
      expected = Array(source[:audio_channel_layouts])
      actual = Array(output[:audio_channel_layouts])
      return if expected.empty? && actual.empty?

      [expected.length, actual.length].max.times do |index|
        next if AudioLayout.same?(expected[index], actual[index])

        raise VerificationError,
              "audio track #{index + 1} channel layout changed from " \
              "#{expected[index].inspect} to #{actual[index].inspect}"
      end
    end

    def verify_parameter(source, output, key, label)
      expected = Array(source[key])
      actual = Array(output[key])
      return if expected.empty? && actual.empty?

      [expected.length, actual.length].max.times do |index|
        next if expected[index] == actual[index]

        raise VerificationError,
              "audio track #{index + 1} #{label} changed from #{expected[index].inspect} to #{actual[index].inspect}"
      end
    end

    def verify_alac_depth(index, source_depth, output_depth)
      label = "audio track #{index + 1}"
      raise VerificationError, "#{label} bit depth unavailable" if source_depth.to_i <= 0 || output_depth.to_i <= 0
      raise VerificationError, "#{label} exceeds ALAC precision" if source_depth > 24
      return if output_depth >= source_depth

      raise VerificationError, "#{label} precision lost: #{source_depth}-bit to #{output_depth}-bit"
    end
  end
end
