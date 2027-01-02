# frozen_string_literal: true

module MediaCompressor
  # Runs per-path planning work across worker threads while preserving order.
  class PlanRunner
    def initialize(options)
      @options = options
    end

    def run(paths, progress: nil, &work)
      return [] if paths.empty?

      workers = worker_count(paths)
      return sequential(paths, progress, &work) if workers <= 1

      parallel(paths, workers, progress, &work)
    end

    private

    def sequential(paths, progress, &work)
      paths.each_with_index.map do |path, index|
        work.call(path).tap { progress&.call(index + 1, paths.length) }
      end
    end

    def parallel(paths, workers, progress, &work)
      results = Array.new(paths.length)
      mutex = Mutex.new
      completed = 0
      WorkerPool.new(workers).run(paths) do |_slot, path, index|
        results[index] = work.call(path)
        mutex.synchronize do
          completed += 1
          progress&.call(completed, paths.length)
        end
      end
      results
    end

    def worker_count(paths)
      configured = @options.respond_to?(:jobs) ? @options.jobs : nil
      [configured || WorkerLimits.automatic, paths.length].min
    end
  end
end
