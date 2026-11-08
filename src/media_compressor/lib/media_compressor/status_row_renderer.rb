# frozen_string_literal: true

module MediaCompressor
  # Formats one StatusTable row with fixed columns and a width-fitted path.
  class StatusRowRenderer
    Layout = Struct.new(:bar_cells, :detail_width, :compact_mode, keyword_init: true)
    MIN_POSITION_DIGITS = 4
    CATEGORY_COLORS = {
      image: :cyan,
      video: :magenta,
      audio: :yellow
    }.freeze

    def initialize(style)
      @style = style
    end

    def render(plan, index, total, width, attributes)
      layout = layout_for(width)
      columns = if layout.compact_mode
                  compact_columns(index, total, attributes)
                else
                  full_columns(plan, index, total, layout, attributes)
                end
      prefix_plain = "#{columns.map(&:first).join(' ')} "
      prefix_colored = "#{columns.map(&:last).join(' ')} "
      path = Paths.display_path(plan.source)
      target = attributes[:target]
      return prefix_colored + TerminalText.fit_path(path, target, nil) if width.nil?

      path_width = width - TerminalWidth.width(prefix_plain)
      return TerminalText.truncate(prefix_plain + path, width) if path_width <= 0

      prefix_colored + TerminalText.fit_path(path, target, path_width)
    end

    private

    def layout_for(width)
      return Layout.new(bar_cells: 8, detail_width: 16, compact_mode: false) if width.nil?
      return Layout.new(bar_cells: 0, detail_width: 0, compact_mode: true) if width < 64

      if width >= 100
        Layout.new(bar_cells: 8, detail_width: 16, compact_mode: false)
      elsif width >= 90
        Layout.new(bar_cells: 6, detail_width: 14, compact_mode: false)
      else
        Layout.new(bar_cells: 4, detail_width: 0, compact_mode: false)
      end
    end

    def full_columns(plan, index, total, layout, attributes)
      state = state_text(attributes[:state])
      color = attributes[:state_color]
      pos = position(index, total)
      columns = [
        [pos, @style.dim(pos)],
        [category_text(plan), category_colored(plan)],
        [attributes[:spinner], @style.paint(attributes[:spinner], color)],
        [state, @style.paint(state, color)],
        progress_bar(attributes[:fraction], layout.bar_cells)
      ]
      percent = percent_text(attributes[:fraction])
      columns << [percent, @style.paint(percent, color)]
      columns << detail_column(attributes[:detail], layout.detail_width) if layout.detail_width.positive?
      columns
    end

    def compact_columns(index, total, attributes)
      pos = position(index, total)
      state = state_text(attributes[:state])
      percent = percent_text(attributes[:fraction])
      [
        [pos, @style.dim(pos)],
        [state, @style.paint(state, attributes[:state_color])],
        [percent, @style.paint(percent, attributes[:state_color])]
      ]
    end

    def category_text(plan)
      plan.category.to_s[0, 6].ljust(6)
    end

    def category_colored(plan)
      color = CATEGORY_COLORS.fetch(plan.category, :cyan)
      @style.paint(category_text(plan), color)
    end

    def position(index, total)
      width = [total.to_s.length, MIN_POSITION_DIGITS].max
      "[#{index.to_s.rjust(width)}/#{total.to_s.rjust(width)}]"
    end

    def state_text(state)
      state.to_s[0, 10].ljust(10)
    end

    def detail_column(detail, width)
      clean = TerminalWidth.sanitize(detail.to_s.gsub(/\s+/, ' '))
      text = TerminalWidth.ljust(TerminalWidth.truncate(clean, width), width)
      [text, @style.dim(text)]
    end

    def progress_bar(fraction, cells)
      if fraction.nil?
        plain = "[#{'·' * cells}]"
        return [plain, @style.dim(plain)]
      end

      value = [[fraction, 0.0].max, 1.0].min
      filled = (value * cells).round
      plain = "[#{'█' * filled}#{'░' * (cells - filled)}]"
      colored = "[#{@style.green('█' * filled)}#{@style.dim('░' * (cells - filled))}]"
      [plain, colored]
    end

    def percent_text(fraction)
      return '--%'.rjust(4) if fraction.nil?

      value = [[fraction, 0.0].max, 1.0].min
      "#{(value * 100).round}%".rjust(4)
    end
  end
end
