# frozen_string_literal: true

module MediaCompressor
  # Shows a single updating activity line while scanning or planning.
  class ActivityDisplay
    TICK_INTERVAL = 0.25
    REFRESH_INTERVAL = 0.1
    NON_TTY_INTERVAL = 2.0
    SPINNER = ['|', '/', '-', '\\'].freeze

    def initialize(io: $stdout, style: nil)
      @io = io
      @style = style || Style.new(false)
      @interactive = interactive_io?
      @region = TerminalRegion.new(io)
      @mutex = Mutex.new
      @text = nil
      @last_draw = @interactive ? nil : Time.now
      @closed = false
      @ticker = ProgressTicker.new(TICK_INTERVAL) { tick } if @interactive
    end

    def interactive?
      @interactive
    end

    def update(text)
      @mutex.synchronize do
        return if @closed

        @text = text.to_s
        now = Time.now
        if @interactive
          redraw_locked(now) if due?(now, REFRESH_INTERVAL)
        elsif due?(now, NON_TTY_INTERVAL)
          print_plain_locked(now)
        end
      end
    end

    def finish
      @ticker&.stop
    ensure
      Thread.handle_interrupt(Object => :never) { close_region }
    end

    private

    def close_region
      @mutex.synchronize do
        return if @closed

        @closed = true
        if @interactive
          @region.close
        elsif @io.respond_to?(:flush)
          @io.flush
        end
      end
    end

    def interactive_io?
      return false if ENV['TERM'] == 'dumb'

      @io.respond_to?(:tty?) && @io.tty?
    end

    def due?(now, interval)
      @last_draw.nil? || (now - @last_draw) >= interval
    end

    def tick
      @mutex.synchronize do
        return if @closed || @text.nil?

        redraw_locked(Time.now)
      end
    end

    def redraw_locked(now)
      @last_draw = now
      @region.draw([formatted_line(now, color: true)])
    end

    def print_plain_locked(now)
      @last_draw = now
      @region.puts(TerminalText.sanitize(formatted_line(now, color: false)))
    end

    def formatted_line(now, color:)
      spinner = SPINNER[(now.to_f * 4).to_i % SPINNER.length]
      line = "#{spinner} #{@text}"
      fitted = if @interactive
                 TerminalText.truncate(line, @region.width)
               else
                 TerminalText.sanitize(line)
               end
      color ? @style.paint(fitted, :cyan) : fitted
    end
  end
end
