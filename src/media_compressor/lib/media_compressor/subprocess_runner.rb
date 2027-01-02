# frozen_string_literal: true

module MediaCompressor
  # Runs tracked child processes in their own process groups.
  class SubprocessRunner
    attr_reader :tracker

    def initialize(tracker = ProcessTracker.new)
      @tracker = tracker
    end

    def with_process(command)
      @tracker.check!
      @tracker.process(command) do |stdin, stdout, stderr, wait_thr|
        stdin.close
        yield(stdout, stderr, wait_thr)
      end
    end

    def capture3(command)
      @tracker.check!
      readers = []
      result = nil
      begin
        with_process(command) do |stdout, stderr, wait_thr|
          out_reader = reader_thread(stdout)
          err_reader = reader_thread(stderr)
          readers << out_reader << err_reader
          status = wait_thr.value
          @tracker.terminate_group(wait_thr.pid)
          stdout_data = out_reader.value
          stderr_data = err_reader.value
          @tracker.check!
          result = [stdout_data, stderr_data, status]
        end
      ensure
        readers.each { |thread| thread.join unless thread == Thread.current }
      end
      @tracker.check!
      result
    end

    private

    def reader_thread(stream)
      Thread.new do
        stream.read
      rescue IOError
        ''
      end
    end
  end
end
