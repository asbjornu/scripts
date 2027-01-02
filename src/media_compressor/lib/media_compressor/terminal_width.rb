# frozen_string_literal: true

require_relative 'unicode_width'

module MediaCompressor
  # Terminal display-cell width and control-character escaping helpers.
  module TerminalWidth
    CONTROL_ESCAPES = {
      "\e" => '\\e',
      "\n" => '\\n',
      "\r" => '\\r',
      "\t" => '\\t'
    }.freeze

    ASCII_CONTROL = /[\x00-\x1f\x7f]/.freeze

    module_function

    def sanitize(text)
      string = text.to_s
      return string if string.ascii_only? && !string.match?(ASCII_CONTROL)

      string.each_char.map do |char|
        codepoint = char.ord
        next char unless UnicodeWidth.control?(codepoint)

        CONTROL_ESCAPES.fetch(char) { format('\\x%02X', codepoint) }
      end.join
    end

    def width(text)
      string = text.to_s
      return string.bytesize if string.ascii_only? && !string.match?(ASCII_CONTROL)

      UnicodeWidth.width(string)
    end

    def truncate(text, max_width)
      return '' if max_width <= 0
      return text if width(text) <= max_width
      return '…' if max_width == 1

      "#{take_prefix(text, max_width - 1)}…"
    end

    def take_prefix(text, max_width)
      return '' if max_width <= 0

      string = text.to_s
      return string[0, max_width].to_s if string.ascii_only? && !string.match?(ASCII_CONTROL)

      result = +''
      used = 0
      UnicodeWidth.clusters(string).each do |cluster|
        cluster_width = UnicodeWidth.cluster_width(cluster)
        break if used + cluster_width > max_width

        result << cluster
        used += cluster_width
      end
      result
    end

    def take_suffix(text, max_width)
      return '' if max_width <= 0

      string = text.to_s
      if string.ascii_only? && !string.match?(ASCII_CONTROL)
        return string if max_width >= string.length

        return string[-max_width, max_width]
      end
      result = +''
      used = 0
      UnicodeWidth.clusters(string).reverse_each do |cluster|
        cluster_width = UnicodeWidth.cluster_width(cluster)
        break if used + cluster_width > max_width

        result.prepend(cluster)
        used += cluster_width
      end
      result
    end

    def ljust(text, target_width)
      padding = target_width - width(text)
      padding.positive? ? "#{text}#{' ' * padding}" : text
    end
  end
end
