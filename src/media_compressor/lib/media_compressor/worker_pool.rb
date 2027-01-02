# frozen_string_literal: true

module MediaCompressor
  # Runs work items across a fixed number of worker threads.
  class WorkerPool
    def initialize(workers)
      @workers = workers
    end

    def run(items, &work)
      return if items.empty?

      queue = Queue.new
      items.each_with_index { |item, index| queue << [item, index] }
      threads = []
      Thread.handle_interrupt(Interrupt => :never) do
        [@workers, items.length].min.times do |slot|
          threads << worker_thread(slot, queue, work)
        end
      end
      join_workers(threads)
    rescue Interrupt, StandardError
      Thread.handle_interrupt(Interrupt => :never) { WorkerStopper.stop(threads) }
      raise
    end

    private

    def worker_thread(slot, queue, work)
      parent_cache = Thread.current[:media_compressor_case_cache]
      parent_probe = Thread.current[:media_compressor_case_probe]
      thread = Thread.new do
        install_case_sensitivity_cache(parent_cache, parent_probe)
        Thread.handle_interrupt(Interrupt => :immediate) do
          loop do
            item = pop(queue)
            break unless item

            work.call(slot, item[0], item[1])
          end
        end
      end
      thread.report_on_exception = false if thread.respond_to?(:report_on_exception=)
      thread
    end

    def install_case_sensitivity_cache(cache, probe)
      return unless cache

      Thread.current[:media_compressor_case_cache] = cache.dup
      Thread.current[:media_compressor_case_probe] = probe
    end

    def pop(queue)
      queue.pop(true)
    rescue ThreadError
      nil
    end

    def join_workers(threads)
      failure = nil
      threads.each do |thread|
        thread.join
      rescue StandardError => e
        failure ||= e
      end
      raise failure if failure
    end
  end
end
