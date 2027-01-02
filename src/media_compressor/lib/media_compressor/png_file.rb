# frozen_string_literal: true

module MediaCompressor
  # Streams PNG chunks and parses header fields.
  module PngFile
    class InvalidError < StandardError; end

    SIGNATURE = "\x89PNG\r\n\x1a\n".b.freeze
    IHDR_LENGTH = 13
    BLOCK_SIZE = 64 * 1024

    module_function

    def each_chunk(path, block_size: BLOCK_SIZE, &block)
      File.open(path, 'rb') do |file|
        raise InvalidError unless file.read(8) == SIGNATURE

        loop do
          header = file.read(8)
          raise InvalidError unless header && header.bytesize == 8

          length, type = header.unpack('NA4')
          break unless yield_chunk(file, type, length, block_size, &block)
          break if type == 'IEND'
        end
      end
      true
    rescue SystemCallError, InvalidError
      false
    end

    def yield_chunk(file, type, length, block_size, &block)
      if type == 'IHDR'
        raise InvalidError unless length == IHDR_LENGTH

        block.call(type, read_exact(file, length))
        skip_exact(file, 4)
      elsif type == 'IDAT'
        remaining = length
        while remaining.positive?
          data = read_exact(file, [remaining, block_size].min)
          block.call(type, data)
          remaining -= data.bytesize
        end
        skip_exact(file, 4)
      else
        skip_exact(file, length + 4)
        block.call(type, nil)
      end
      true
    end

    def read_exact(file, length)
      data = file.read(length)
      raise InvalidError unless data && data.bytesize == length

      data
    end

    def skip_exact(file, length)
      return if length.zero?

      file.seek(length, IO::SEEK_CUR)
      raise InvalidError if file.pos > file.size
    end

    def parse_header(data)
      return nil unless data.bytesize == IHDR_LENGTH

      width, height, bit_depth, color_type, compression, filter, interlace = data.unpack('NNCCCCC')
      return nil unless compression.zero? && filter.zero?

      { width: width, height: height, bit_depth: bit_depth,
        color_type: color_type, interlace: interlace }
    end
  end
end
