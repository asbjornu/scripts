# frozen_string_literal: true

module MediaCompressor
  # Requests worker threads to stop, then waits briefly before killing them.
  module WorkerStopper
    module_function

    def stop(threads)
      return unless threads

      signal(threads)
      finish(threads)
    end

    def finish(threads)
      return unless threads

      join_until(threads, Time.now + 2.0)
      kill(threads)
      join_threads(threads)
    end

    def signal(threads)
      return unless threads

      threads.each { |thread| thread.raise(Interrupt) if thread.alive? }
    end

    def join_until(threads, deadline)
      threads.each do |thread|
        remaining = deadline - Time.now
        break if remaining <= 0

        thread.join(remaining)
      rescue StandardError, Interrupt
        nil
      end
    end

    def kill(threads)
      threads.each { |thread| thread.kill if thread.alive? }
    end

    def join_threads(threads)
      threads.each do |thread|
        thread.join
      rescue StandardError, Interrupt
        nil
      end
    end
  end
end
