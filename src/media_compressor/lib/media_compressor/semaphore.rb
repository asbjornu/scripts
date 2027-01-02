# frozen_string_literal: true

module MediaCompressor
  # A counting semaphore built on Mutex and ConditionVariable.
  class Semaphore
    def initialize(limit)
      @limit = limit
      @mutex = Mutex.new
      @condition = ConditionVariable.new
      @count = 0
    end

    def acquire
      @mutex.synchronize do
        @condition.wait(@mutex) while @count >= @limit
        @count += 1
      end
    end

    def release
      @mutex.synchronize do
        @count -= 1
        @condition.signal
      end
    end
  end
end
