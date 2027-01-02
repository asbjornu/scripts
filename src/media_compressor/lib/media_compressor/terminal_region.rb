# frozen_string_literal: true

require 'io/console'
require_relative 'terminal_width'

module MediaCompressor
  # Manages a block of in-place progress lines at the bottom of a terminal.
  class TerminalRegion
    def initialize(io)
      @io = io
      @rendered_lines = 0
      @cursor_hidden = false
    end

    def draw(lines)
      replace(lines, lines.length)
    end

    def commit(committed, active)
      replace(committed + active, active.length)
    end

    def clear
      return if @rendered_lines.zero?

      lines = [@rendered_lines, max_active_rows].min
      @rendered_lines = 0
      return if lines.zero?

      frame = +"\e[#{lines}A"
      lines.times { frame << "\r\e[2K\n" }
      frame << "\e[#{lines}A"
      write_frame(frame)
    end

    def puts(text)
      @io.puts text
      @io.flush
    end

    def flush
      @io.flush
    end

    def close
      clear
      show_cursor
      @io.flush
    end

    def width
      return 80 unless @io.respond_to?(:winsize)

      size = @io.winsize[1]
      size.positive? ? size : 80
    rescue StandardError
      80
    end

    def height
      return 24 unless @io.respond_to?(:winsize)

      size = @io.winsize[0]
      size.positive? ? size : 24
    rescue StandardError
      24
    end

    def max_active_rows
      [height - 1, 0].max
    end

    private

    def replace(lines, active_count)
      previous = [@rendered_lines, max_active_rows].min
      committed_count = [lines.length - active_count, 0].max
      committed = lines.first(committed_count)
      visible_active = lines.drop(committed_count).first(max_active_rows)
      rendered = committed + visible_active
      frame = +''
      frame << hide_cursor_sequence
      frame << "\e[#{previous}A" if previous.positive?
      rendered.each { |line| append_line(frame, line) }
      excess = previous - rendered.length
      if excess.positive?
        excess.times { frame << "\r\e[2K\n" }
        frame << "\e[#{excess}A"
      end
      @rendered_lines = visible_active.length
      write_frame(frame)
    end

    ANSI_COLOR = /\e\[[0-9;]*m/.freeze

    def append_line(frame, line)
      frame << "\r#{line}"
      frame << "\e[K" unless visible_width(line) >= width
      frame << "\n"
    end

    def visible_width(line)
      TerminalWidth.width(line.gsub(ANSI_COLOR, ''))
    end

    def write_frame(frame)
      @io.write(frame)
      @io.flush
    end

    def hide_cursor_sequence
      return '' if @cursor_hidden

      @cursor_hidden = true
      "\e[?25l"
    end

    def show_cursor
      return unless @cursor_hidden

      @io.write("\e[?25h")
      @cursor_hidden = false
    end
  end
end
