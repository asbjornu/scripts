# frozen_string_literal: true

module MediaCompressor
  # Reverses PNG scanline filters.
  module PngUnfilter
    module_function

    def unfilter_row(filter, row, previous, bytes_per_pixel)
      case filter
      when 0 then row
      when 1 then unfilter_sub(row, bytes_per_pixel)
      when 2 then unfilter_up(row, previous)
      when 3 then unfilter_average(row, previous, bytes_per_pixel)
      when 4 then unfilter_paeth(row, previous, bytes_per_pixel)
      end
    end

    def unfilter_sub(row, bytes_per_pixel)
      index = bytes_per_pixel
      while index < row.bytesize
        row.setbyte(index, (row.getbyte(index) + row.getbyte(index - bytes_per_pixel)) & 0xff)
        index += 1
      end
      row
    end

    def unfilter_up(row, previous)
      index = 0
      while index < row.bytesize
        row.setbyte(index, (row.getbyte(index) + previous.getbyte(index)) & 0xff)
        index += 1
      end
      row
    end

    def unfilter_average(row, previous, bytes_per_pixel)
      index = 0
      while index < row.bytesize
        left = index >= bytes_per_pixel ? row.getbyte(index - bytes_per_pixel) : 0
        up = previous.getbyte(index)
        row.setbyte(index, (row.getbyte(index) + ((left + up) >> 1)) & 0xff)
        index += 1
      end
      row
    end

    def unfilter_paeth(row, previous, bytes_per_pixel)
      index = 0
      while index < row.bytesize
        left = index >= bytes_per_pixel ? row.getbyte(index - bytes_per_pixel) : 0
        up = previous.getbyte(index)
        upper_left = index >= bytes_per_pixel ? previous.getbyte(index - bytes_per_pixel) : 0
        row.setbyte(index, (row.getbyte(index) + paeth(left, up, upper_left)) & 0xff)
        index += 1
      end
      row
    end

    def paeth(left, above, upper_left)
      estimate = left + above - upper_left
      left_distance = (estimate - left).abs
      above_distance = (estimate - above).abs
      upper_left_distance = (estimate - upper_left).abs
      return left if left_distance <= above_distance && left_distance <= upper_left_distance
      return above if above_distance <= upper_left_distance

      upper_left
    end
  end
end
