# frozen_string_literal: true

module MediaCompressor
  # Periodically invokes a callback until stopped.
  class ProgressTicker
    def initialize(interval, &callback)
      @interval = interval
      @callback = callback
      @stopped = false
      @thread = Thread.new { run }
      @thread.report_on_exception = false if @thread.respond_to?(:report_on_exception=)
    end

    def stop
      @stopped = true
      begin
        @thread.wakeup
      rescue ThreadError
        nil
      end
      @thread.join(1)
    end

    private

    def run
      until @stopped
        sleep @interval
        @callback.call unless @stopped
      end
    end
  end
end
