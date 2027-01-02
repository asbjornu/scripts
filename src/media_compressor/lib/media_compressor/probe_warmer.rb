# frozen_string_literal: true

module MediaCompressor
  # Warms the probe cache concurrently so planning has visible progress.
  class ProbeWarmer
    def initialize(options, probe, paths, io: $stdout, style: nil)
      @options = options
      @probe = probe
      @paths = paths
      @io = io
      @style = style
    end

    def run
      Paths.with_case_sensitivity_cache(probe: @options.apply) do
        items = candidates
        return if items.empty?

        workers = workers_for
        progress = ProgressDisplay.new(io: @io, slots: [workers, items.length].min, style: @style)
        begin
          WorkerPool.new(workers).run(items) do |slot, candidate, index|
            analyze(slot, candidate, index + 1, items.length, progress)
          end
        ensure
          progress.close
        end
      end
    end

    private

    def candidates
      @paths.each_with_object([]) do |path, list|
        candidate = probe_candidate(path)
        list << candidate if candidate
      end
    end

    def probe_candidate(path)
      return nil if File.symlink?(path) || !File.file?(path)
      return nil if ignored_path?(path)

      category = Formats.category(path)
      return nil unless %i[video audio].include?(category)
      return nil unless @options.only.include?(category)
      return nil if target_blocked?(path, category)

      [Plan.new(source: path, category: category), category]
    end

    def ignored_path?(path)
      Paths.excluded_path?(path, @options.excluded_paths) ||
        Paths.protected_package?(path, @options.photos_libraries)
    end

    def target_blocked?(path, category)
      target = category == :video ? video_target(path) : Paths.audio_target(path)
      return true if Paths.excluded_path?(target, @options.excluded_paths)

      Paths.target_blocked?(path, target, @options.reencode)
    end

    def video_target(path)
      target = Paths.video_target(path)
      return target unless @options.keep_originals && Paths.in_place?(path, target)

      Paths.compressed_target(path)
    end

    def workers_for
      @options.jobs || WorkerLimits.automatic
    end

    def analyze(slot, candidate, position, total, progress)
      plan, category = candidate
      progress.start(slot, plan, position, total, 'analyzing')
      begin
        if category == :video
          @probe.video(plan.source, scan_packets: false)
        else
          @probe.audio(plan.source, scan_packets: false)
        end
      rescue StandardError
        nil
      ensure
        progress.complete(slot) {}
      end
    end
  end
end
