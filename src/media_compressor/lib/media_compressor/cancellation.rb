# frozen_string_literal: true

module MediaCompressor
  # Shared cancellation state checked by workers.
  class Cancellation
    def initialize
      @mutex = Mutex.new
      @cancelled = false
    end

    def cancel!
      @mutex.synchronize { @cancelled = true }
    end

    def cancelled?
      @mutex.synchronize { @cancelled }
    end

    def check!
      raise Interrupt if cancelled?
    end
  end
end
