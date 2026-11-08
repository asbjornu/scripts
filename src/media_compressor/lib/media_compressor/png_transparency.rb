# frozen_string_literal: true

require 'zlib'
require_relative 'png_file'
require_relative 'png_unfilter'

module MediaCompressor
  # Checks whether a PNG alpha channel contains only fully opaque samples.
  module PngTransparency
    module_function

    def fully_opaque?(path)
      state = nil
      valid = PngFile.each_chunk(path) do |type, data|
        state, ok = handle_chunk(type, data, state)
        return false unless ok
      end
      valid && finish_state(state)
    rescue SystemCallError, Zlib::Error
      false
    ensure
      close_inflater(state)
    end

    def handle_chunk(type, data, state)
      return [state, true] unless %w[IHDR IDAT].include?(type)

      if type == 'IHDR'
        state = build_state(PngFile.parse_header(data))
        [state, !state.nil?]
      else
        [state, !state.nil? && consume_idat(state, data)]
      end
    end

    def build_state(header)
      return nil unless header && opaque_alpha_format?(header)

      shape = pixel_shape(header)
      {
        inflater: Zlib::Inflate.new,
        shape: shape,
        row_bytes: shape[:row_size] + 1,
        previous: "\0".b * shape[:row_size],
        pending: +''.b,
        rows_left: header[:height],
        width: header[:width]
      }
    end

    def opaque_alpha_format?(header)
      header[:width].positive? && header[:height].positive? && [4, 6].include?(header[:color_type]) &&
        [8, 16].include?(header[:bit_depth]) && header[:interlace].zero?
    end

    def consume_idat(state, data)
      state[:inflater].inflate(data) do |chunk|
        return false unless consume_decompressed(state, chunk)
      end
      true
    end

    def consume_decompressed(state, chunk)
      state[:pending] << chunk
      while state[:rows_left].positive? && state[:pending].bytesize >= state[:row_bytes]
        return false unless consume_row(state)
      end
      state[:rows_left].positive? || state[:pending].empty?
    end

    def consume_row(state)
      pending = state[:pending]
      row = pending.byteslice(1, state[:shape][:row_size])
      state[:pending] = pending.byteslice(state[:row_bytes], pending.bytesize - state[:row_bytes]) || +''.b
      row = PngUnfilter.unfilter_row(pending.getbyte(0), row, state[:previous], state[:shape][:bytes_per_pixel])
      return false unless row && alpha_opaque?(row, state[:width], state[:shape])

      state[:previous] = row
      state[:rows_left] -= 1
      true
    end

    def finish_state(state)
      return false unless state && state[:rows_left].zero? && state[:pending].empty?

      consume_decompressed(state, state[:inflater].finish) &&
        state[:rows_left].zero? && state[:pending].empty? && state[:inflater].finished?
    end

    def close_inflater(state)
      return unless state && state[:inflater]

      state[:inflater].close
    rescue Zlib::Error
      nil
    end

    def pixel_shape(header)
      sample_bytes = header[:bit_depth] / 8
      channels = header[:color_type] == 6 ? 4 : 2
      bytes_per_pixel = channels * sample_bytes
      {
        sample_bytes: sample_bytes,
        bytes_per_pixel: bytes_per_pixel,
        row_size: header[:width] * bytes_per_pixel,
        alpha_offset: (channels - 1) * sample_bytes
      }
    end

    def alpha_opaque?(row, width, shape)
      opaque = shape[:sample_bytes] == 2 ? 0xffff : 0xff
      index = 0
      while index < width
        position = index * shape[:bytes_per_pixel] + shape[:alpha_offset]
        value = if shape[:sample_bytes] == 2
                  (row.getbyte(position) << 8) | row.getbyte(position + 1)
                else
                  row.getbyte(position)
                end
        return false unless value == opaque

        index += 1
      end
      true
    end
  end
end
