# frozen_string_literal: true

module MediaCompressor
  # Thread-safe in-place terminal progress display.
  class ProgressDisplay
    TICK_INTERVAL = 0.25

    def initialize(io:, slots:, style:)
      @io = io
      @slots = Array.new(slots)
      @table = StatusTable.new(style)
      @region = TerminalRegion.new(io)
      @mutex = Mutex.new
      @closed = false
      @ticker = ProgressTicker.new(TICK_INTERVAL) { tick } if interactive? && slots.positive?
    end

    def interactive?
      return false if ENV['TERM'] == 'dumb'

      @io.respond_to?(:tty?) && @io.tty?
    end

    def start(slot, plan, position, total, label = 'starting')
      return unless interactive?

      @mutex.synchronize do
        @slots[slot] = {
          plan: plan,
          index: position,
          total: total,
          phase: label.to_sym,
          detail: label,
          fraction: nil
        }
        redraw_locked
      end
    end

    def update(slot, phase, fraction = nil, detail = nil)
      return unless interactive?

      @mutex.synchronize do
        job = @slots[slot]
        return unless job

        job[:phase] = phase
        job[:fraction] = fraction
        job[:detail] = detail
        redraw_locked
      end
    end

    def complete(slot, committed = nil)
      @mutex.synchronize do
        @slots[slot] = nil
        if interactive?
          @region.commit(Array(committed), active_lines)
        elsif block_given?
          yield
        end
      end
    end

    def log(text)
      @mutex.synchronize do
        if interactive?
          @region.commit([text], active_lines)
        else
          @region.puts text
        end
      end
    end

    def close
      @closed = true
      begin
        @ticker&.stop
      ensure
        Thread.handle_interrupt(Object => :never) { close_region }
      end
    end

    private

    def close_region
      @mutex.synchronize { @region.close }
    end

    def tick
      @mutex.synchronize do
        return if @closed || !active?

        redraw_locked
      end
    end

    def active?
      @slots.any?
    end

    def redraw_locked
      @region.draw(active_lines)
    end

    def active_lines
      @slots.compact.first(@region.max_active_rows).map { |job| @table.active(job, @region.width) }
    end
  end
end
