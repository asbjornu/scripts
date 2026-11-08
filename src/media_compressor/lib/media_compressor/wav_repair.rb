# frozen_string_literal: true

module MediaCompressor
  # Rewraps RIFF/WAVE files with malformed trailing chunks into temporary copies.
  class WavRepair
    WAV_EXTENSIONS = %w[.wav .wave].freeze

    class << self
      def with_source(path)
        repaired = repair(path)
        return yield(path) unless repaired

        begin
          yield(repaired)
        ensure
          WavCopy.remove(repaired)
        end
      end

      def repair(path)
        return nil unless WAV_EXTENSIONS.include?(File.extname(path).downcase)

        size = File.size(path)
        header = File.binread(path, 12)
        return nil unless riff_wave_header?(header)

        valid_length = valid_prefix_length(path, size)
        return nil unless valid_length && valid_length < size

        WavCopy.create(path, header, valid_length)
      rescue SystemCallError, CommandError
        nil
      end

      private

      def riff_wave_header?(header)
        header && header.bytesize == 12 &&
          header.byteslice(0, 4) == 'RIFF' && header.byteslice(8, 4) == 'WAVE'
      end

      def valid_prefix_length(path, size)
        state = { position: 12, valid_end: 12, has_data: false, invalid: false }
        File.open(path, 'rb') { |file| scan_chunks(file, size, state) }
        state[:invalid] && state[:has_data] && state[:valid_end] > 12 ? state[:valid_end] : nil
      end

      def scan_chunks(file, size, state)
        while state[:position] < size
          break if scan_chunk(file, size, state) == :stop
        end
      end

      def scan_chunk(file, size, state)
        chunk = read_chunk_header(file, state[:position])
        return :stop unless chunk

        id, length = chunk
        if id == 'LIST' && length < 4
          state[:invalid] = malformed_list_at_end?(state[:position], length, size)
          return :stop
        end
        chunk_end = state[:position] + 8 + length + (length & 1)
        if chunk_end > size
          state[:invalid] = discardable_truncated_chunk?(id, state[:has_data])
          return :stop
        end
        state[:has_data] = true if id == 'data' && length.positive?
        state[:valid_end] = chunk_end
        state[:position] = chunk_end
        :continue
      end

      def discardable_truncated_chunk?(id, has_data)
        id != 'data' && has_data
      end

      def malformed_list_at_end?(position, length, size)
        declared_end = position + 8 + length + (length & 1)
        declared_end >= size
      end

      def read_chunk_header(file, position)
        file.seek(position)
        chunk_header = file.read(8)
        chunk_header && chunk_header.bytesize == 8 ? chunk_header.unpack('a4V') : nil
      end
    end
  end
end
