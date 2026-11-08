# frozen_string_literal: true

module MediaCompressor
  # Runs conversion plans across a pool of worker threads.
  class JobRunner
    def initialize(limits, converter, progress, reporter)
      @limits = limits
      @converter = converter
      @progress = progress
      @reporter = reporter
    end

    def run
      return if @limits.slots.zero?

      threads = []
      Thread.handle_interrupt(Interrupt => :never) do
        start_workers(threads)
      end
      join_workers(threads)
    rescue Interrupt, StandardError
      Thread.handle_interrupt(Interrupt => :never) do
        @converter.request_cancel
        WorkerStopper.signal(threads)
        @converter.finish_cancel
        WorkerStopper.finish(threads)
      end
      raise
    end

    private

    def start_workers(threads)
      semaphore = Semaphore.new(@limits.total)
      media_queue = queue_for(@limits.media_jobs)
      video_queue = queue_for(@limits.video_jobs)
      @limits.media_workers.times do |slot|
        threads << worker_thread(slot, media_queue, semaphore)
      end
      @limits.video_workers.times do |offset|
        threads << worker_thread(@limits.media_workers + offset, video_queue, semaphore)
      end
    end

    def queue_for(jobs)
      Queue.new.tap { |queue| jobs.each { |job| queue << job } }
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

    def worker_thread(slot, queue, semaphore)
      thread = Thread.new do
        Thread.handle_interrupt(Interrupt => :immediate) do
          loop do
            break if @converter.cancel_requested?

            item = pop(queue)
            break unless item

            semaphore.acquire
            begin
              break if @converter.cancel_requested?

              process(slot, item[0], item[1])
            ensure
              semaphore.release
            end
          end
        end
      end
      thread.report_on_exception = false if thread.respond_to?(:report_on_exception=)
      thread
    end

    def pop(queue)
      queue.pop(true)
    rescue ThreadError
      nil
    end

    def process(slot, plan, index)
      @progress.start(slot, plan, index + 1, @limits.total_plans)
      result = begin
        @converter.convert(plan, progress_callback(slot))
      rescue Interrupt
        @progress.complete(slot) {}
        raise
      rescue StandardError => e
        failed_result(plan, e)
      end
      finish(slot, result, index + 1)
    end

    def finish(slot, result, index)
      if @progress.interactive?
        lines = @reporter.result_messages(result, index).map(&:last)
        @progress.complete(slot, lines)
      else
        @progress.complete(slot) { @reporter.result(result, index) }
      end
    end

    def progress_callback(slot)
      return nil unless @progress.interactive?

      lambda do |phase, fraction = nil, detail = nil|
        @progress.update(slot, phase, fraction, detail)
      end
    end

    def failed_result(plan, error)
      Result.new(plan: plan, status: :failed, source_size: plan.source_size, message: error.message)
    end
  end
end
