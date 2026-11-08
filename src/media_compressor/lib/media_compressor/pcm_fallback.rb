# frozen_string_literal: true

module MediaCompressor
  # Allows only a positively identified trailing incomplete PCM packet.
  class PcmFallback
    INVALID_PACKET = /Invalid PCM packet, data has size (\d+) but at least a size of (\d+)/.freeze

    def initialize(probe)
      @probe = probe
    end

    def recover(path, info, message)
      return nil unless Formats.all_pcm?(info[:audio_codecs])

      frame_bytes = frame_bytes(info)
      return nil unless frame_bytes

      sizes = packet_sizes(path)
      return nil unless sizes

      details = packet_details(message, sizes, frame_bytes)
      return nil unless details && valid_frame_details?(frame_bytes, details)
      return nil unless valid_packet_sizes?(sizes, frame_bytes, details[:leftover])

      details
    end

    def validator(details)
      lambda do |stderr|
        lines = stderr.lines.map(&:strip).reject(&:empty?)
        valid_stderr_lines?(lines, details)
      end
    end

    private

    def valid_stderr_lines?(lines, details)
      return false unless lines.length.between?(1, 2)
      return false unless packet_error_line?(lines.first, details)

      lines.drop(1).all? { |line| line.include?('Decoding error: Invalid data found when processing input') }
    end

    def packet_error_line?(line, details)
      line.match?(
        /Invalid PCM packet, data has size #{details[:leftover]} but at least a size of #{details[:required]} (?:was expected|bytes)/
      )
    end

    def packet_details(message, sizes, frame_bytes)
      match = message.match(INVALID_PACKET)
      return { leftover: match[1].to_i, required: match[2].to_i } if match
      return nil unless message.include?('corrupt input packet in stream 0')

      { leftover: sizes.last % frame_bytes, required: frame_bytes }
    end

    def valid_frame_details?(frame_bytes, details)
      frame_bytes == details[:required] &&
        details[:leftover].positive? && details[:leftover] < frame_bytes
    end

    def packet_sizes(path)
      sizes = Array(@probe.audio_packet_sizes(path))
      sizes.empty? || sizes.any? { |size| size <= 0 } ? nil : sizes
    rescue StandardError
      nil
    end

    def valid_packet_sizes?(sizes, frame_bytes, leftover)
      sizes[0...-1].all? { |size| (size % frame_bytes).zero? } &&
        (sizes.last % frame_bytes) == leftover
    end

    def frame_bytes(info)
      depth = Array(info[:audio_bit_depths]).first.to_i
      channels = info[:channels].to_i
      return nil if depth <= 0 || channels <= 0 || (depth % 8) != 0

      channels * (depth / 8)
    end
  end
end
