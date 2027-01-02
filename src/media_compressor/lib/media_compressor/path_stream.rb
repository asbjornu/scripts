# frozen_string_literal: true

module MediaCompressor
  # Reads a list of file paths from standard input.
  class PathStream
    class << self
      def read(io)
        content = io.read.to_s.dup.force_encoding(Encoding::UTF_8).scrub
        content = content.delete_prefix("\uFEFF")
        entries = content.each_line.map(&:chomp).reject(&:empty?)
        entries.map { |entry| normalize(entry) }.uniq
      end

      private

      def normalize(entry)
        literal = expand_path(entry)
        return literal if existing_path?(literal)

        trimmed = entry.strip
        if quoted?(trimmed)
          expand_path(trimmed[1..-2])
        else
          literal
        end
      end

      def expand_path(entry)
        File.expand_path(entry)
      rescue ArgumentError
        File.expand_path(entry.start_with?(File::SEPARATOR) ? entry : File.join('.', entry))
      end

      def existing_path?(path)
        File.exist?(path) || File.symlink?(path)
      end

      def quoted?(entry)
        entry.length > 1 &&
          ((entry.start_with?('"') && entry.end_with?('"')) ||
           (entry.start_with?("'") && entry.end_with?("'")))
      end
    end
  end
end
