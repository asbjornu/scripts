# frozen_string_literal: true

require 'io/console'
require_relative 'terminal_width'
require_relative 'path_abbreviator'

module MediaCompressor
  # Terminal-width-aware path abbreviation and text truncation helpers.
  module TerminalText
    module_function

    def tty_width(io = $stdout)
      return nil unless io.respond_to?(:tty?) && io.tty?

      size = io.winsize[1]
      size.positive? ? size : 80
    rescue StandardError
      80
    end

    def sanitize(text)
      TerminalWidth.sanitize(text)
    end

    def scrub(text)
      text.to_s.dup.force_encoding(Encoding::UTF_8).scrub
    end

    def display_width(text)
      TerminalWidth.width(TerminalWidth.sanitize(text))
    end

    def truncate(text, width)
      TerminalWidth.truncate(TerminalWidth.sanitize(text), width)
    end

    def abbreviate_path(path, max_width)
      PathAbbreviator.abbreviate(TerminalWidth.sanitize(path), max_width)
    end

    def fit_with_path(prefix_plain, prefix_colored, path, suffix, width)
      path = TerminalWidth.sanitize(path)
      suffix = TerminalWidth.sanitize(suffix)
      return prefix_colored + path + suffix if width.nil?

      available = width - TerminalWidth.width(prefix_plain) - TerminalWidth.width(suffix)
      return truncate(prefix_plain + path + suffix, width) if available < 2

      "#{prefix_colored}#{abbreviate_path(path, available)}#{suffix}"
    end

    def fit_path(path, target, width)
      path = TerminalWidth.sanitize(path)
      target = TerminalWidth.sanitize(target) if target
      return with_target(path, target, width) if target
      return path if width.nil?

      abbreviate_path(path, width)
    end

    def with_target(path, target, width)
      path = TerminalWidth.sanitize(path)
      target = TerminalWidth.sanitize(target)
      return "#{path} → #{target}" if width.nil?

      separator = ' → '
      separator_width = TerminalWidth.width(separator)
      return abbreviate_path(path, width) if width <= separator_width + 2

      available = width - separator_width
      extension = File.extname(target)
      target_width = TerminalWidth.width(target)
      target_min = [target_width, [TerminalWidth.width(extension) + 1, 3].max].min
      target_width = target_width_for(target, available, target_min)
      source_width = available - target_width
      "#{abbreviate_path(path, source_width)}#{separator}#{abbreviate_path(target, target_width)}"
    end

    def target_width_for(target, available, target_min)
      target_width = TerminalWidth.width(target)
      return target_width if available >= target_width + 8

      desired = [(available * 0.45).floor, target_min].max
      width = [desired, target_width, available - 2].min
      width.positive? ? width : 1
    end

    def fit_path_message(prefix, path, separator, message, width)
      path = TerminalWidth.sanitize(path)
      message = TerminalWidth.sanitize(message.to_s.gsub(/\s+/, ' '))
      return "#{prefix}#{path}#{separator}#{message}" if width.nil?

      prefix_width = TerminalWidth.width(prefix)
      return truncate(prefix, width) if width <= prefix_width

      remaining = width - prefix_width
      separator_width = TerminalWidth.width(separator)
      message_width = [TerminalWidth.width(message), [(remaining * 0.45).floor, 8].max].min
      path_width = remaining - separator_width - message_width
      return truncate("#{prefix}#{path}#{separator}#{message}", width) if path_width < 2

      path_text = abbreviate_path(path, path_width)
      used = prefix_width + TerminalWidth.width(path_text) + separator_width
      message_text = truncate(message, width - used)
      "#{prefix}#{path_text}#{separator}#{message_text}"
    end
  end
end
