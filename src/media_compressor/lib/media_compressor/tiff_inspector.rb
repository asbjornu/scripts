# frozen_string_literal: true

module MediaCompressor
  # Detects multi-page TIFF files without decoding image data.
  module TiffInspector
    def multipage_tiff?(path)
      File.open(path, 'rb') do |file|
        header = file.read(8)
        return false unless header && header.bytesize == 8

        endian, magic, rest = tiff_header(header)
        return false unless endian
        return tiff_classic_multipage?(file, rest, endian) if magic == 42

        magic == 43 && tiff_bigtiff_multipage?(file, header)
      end
    rescue SystemCallError, EOFError
      false
    end

    def tiff_classic_multipage?(file, rest, endian)
      first = rest[0, 4].unpack1(endian == :little ? 'V' : 'N')
      tiff_next_ifd_offset(file, first, endian).positive?
    end

    def tiff_header(header)
      endian = { 'II' => :little, 'MM' => :big }[header[0, 2]]
      return [nil, nil, nil] unless endian

      [endian, header[2, 2].unpack1(endian == :little ? 'v' : 'n'), header[4, 4]]
    end

    def tiff_next_ifd_offset(file, offset, endian)
      return 0 if offset.zero?

      file.seek(offset)
      count = read_uint(file, 2, endian)
      return 0 unless count

      file.seek(count * 12, IO::SEEK_CUR)
      read_uint(file, 4, endian) || 0
    end

    def tiff_bigtiff_multipage?(file, header)
      endian = tiff_bigtiff_endian(header)
      return false unless endian

      offset = read_big_uint(file, endian)
      return false if offset.nil? || offset.zero?

      file.seek(offset)
      count = read_big_uint(file, endian)
      return false unless count

      file.seek(count * 20, IO::SEEK_CUR)
      next_offset = read_big_uint(file, endian)
      !next_offset.nil? && next_offset.positive?
    end

    def tiff_bigtiff_endian(header)
      endian = { 'II' => :little, 'MM' => :big }[header[0, 2]]
      return nil unless endian

      format = endian == :little ? 'v' : 'n'
      return nil unless header[2, 2].unpack1(format) == 43
      return nil unless header[4, 2].unpack1(format) == 8

      endian
    end

    def read_uint(file, bytes, endian)
      data = file.read(bytes)
      return nil unless data && data.bytesize == bytes

      if bytes == 2
        data.unpack1(endian == :little ? 'v' : 'n')
      else
        data.unpack1(endian == :little ? 'V' : 'N')
      end
    end

    def read_big_uint(file, endian)
      data = file.read(8)
      return nil unless data && data.bytesize == 8

      data.unpack1(endian == :little ? 'Q<' : 'Q>')
    end
  end
end
