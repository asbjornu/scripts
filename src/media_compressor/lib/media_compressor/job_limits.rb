# frozen_string_literal: true

module MediaCompressor
  # Computes automatic and explicit concurrency limits for a set of plans.
  class JobLimits
    RESERVED_CORES = WorkerLimits::RESERVED_CORES
    CORES_PER_VIDEO_WORKER = 4

    attr_reader :total, :media, :video

    def initialize(jobs, plans)
      @auto = jobs.nil?
      @plans = plans
      if jobs
        @total = jobs
        @media = jobs
        @video = jobs
      else
        available = WorkerLimits.automatic
        @total = available
        @media = available
        @video = [(available / CORES_PER_VIDEO_WORKER), 1].max
      end
    end

    def auto?
      @auto
    end

    def total_plans
      @plans.length
    end

    def media_jobs
      @media_jobs ||= indexed_plans.reject { |plan, _| plan.category == :video }
    end

    def video_jobs
      @video_jobs ||= indexed_plans.select { |plan, _| plan.category == :video }
    end

    def media_workers
      [@media, media_jobs.length].min
    end

    def video_workers
      [@video, video_jobs.length].min
    end

    def slots
      media_workers + video_workers
    end

    private

    def indexed_plans
      @indexed_plans ||= @plans.each_with_index.map { |plan, index| [plan, index] }
    end
  end
end
