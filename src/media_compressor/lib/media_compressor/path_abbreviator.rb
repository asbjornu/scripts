# frozen_string_literal: true

module MediaCompressor
  # Shortens filesystem paths component-by-component to fit a width.
  module PathAbbreviator
    module_function

    def abbreviate(path, max_width)
      path = TerminalWidth.sanitize(path)
      return '' if max_width <= 0
      return path if TerminalWidth.width(path) <= max_width

      prefix, components = split_path(path)
      return TerminalWidth.truncate(path, max_width) if components.empty?

      limits = components.map { |component| TerminalWidth.width(component) }
      fit_path(prefix, components, limits, max_width)
    end

    def fit_path(prefix, components, limits, max_width)
      result = shrink(prefix, components, limits, minimums(components, true), max_width)
      return result if TerminalWidth.width(result) <= max_width

      result = tail_result(components, max_width, true)
      return result if result

      result = shrink(prefix, components, limits, minimums(components, false), max_width)
      return result if TerminalWidth.width(result) <= max_width

      tail_result(components, max_width, false) || TerminalWidth.truncate(components.last, max_width)
    end

    def tail_result(components, max_width, soft)
      start = components.length > 2 ? 2 : 1
      start.upto(components.length - 1) do |count|
        kept = components.last(count)
        limits = kept.map { |component| TerminalWidth.width(component) }
        result = shrink('…/', kept, limits, minimums(kept, soft), max_width)
        return result if TerminalWidth.width(result) <= max_width
      end
      nil
    end

    def shrink(prefix, components, limits, minimums, max_width)
      result = render_path(prefix, components, limits)
      while TerminalWidth.width(result) > max_width
        index = longest_shrinkable(limits, minimums)
        break unless index

        limits[index] -= 1
        result = render_path(prefix, components, limits)
      end
      result
    end

    def split_path(path)
      if path.start_with?('~/')
        ['~/', path[2..].split('/')]
      elsif path.start_with?('/')
        ['/', path[1..].split('/')]
      else
        ['', path.split('/')]
      end
    end

    def render_path(prefix, components, limits)
      parts = components.each_with_index.map do |component, index|
        abbreviate_component(component, limits[index], index == components.length - 1)
      end
      "#{prefix}#{parts.join('/')}"
    end

    def longest_shrinkable(limits, minimums)
      candidates = limits.each_index.select { |index| limits[index] > minimums[index] }
      return nil if candidates.empty?

      candidates.max_by { |index| limits[index] }
    end

    def minimums(components, soft)
      components.each_with_index.map do |component, index|
        file = index == components.length - 1
        floor = file ? file_minimum(component, soft) : 2
        [TerminalWidth.width(component), floor].min
      end
    end

    def file_minimum(component, soft)
      extension = File.extname(component)
      extension_width = TerminalWidth.width(extension)
      width = TerminalWidth.width(component)
      return soft ? 10 : 2 if extension.empty? || extension_width >= width

      extension_width + (soft ? 10 : 1)
    end

    def abbreviate_component(name, limit, file)
      width = TerminalWidth.width(name)
      return name if width <= limit
      return '…' if limit <= 1

      if file
        extension = File.extname(name)
        extension_width = TerminalWidth.width(extension)
        if extension_width + 1 <= limit && extension_width < width
          stem = name[0, name.length - extension.length]
          return "#{TerminalWidth.truncate(stem, limit - extension_width)}#{extension}"
        end
      end
      abbreviate_directory(name, limit)
    end

    def abbreviate_directory(name, limit)
      return '…' if limit <= 1
      return TerminalWidth.truncate(name, limit) if limit <= 6

      abbreviate_middle(name, limit)
    end

    def abbreviate_middle(text, max_width)
      return text if TerminalWidth.width(text) <= max_width
      return '' if max_width <= 0
      return '…' if max_width == 1

      left = (max_width - 1) / 2
      right = max_width - 1 - left
      "#{TerminalWidth.take_prefix(text, left)}…#{TerminalWidth.take_suffix(text, right)}"
    end
  end
end
