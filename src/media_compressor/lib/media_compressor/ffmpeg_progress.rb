# frozen_string_literal: true

module MediaCompressor
  # Streams ffmpeg progress lines while propagating callback failures safely.
  class FfmpegProgress
    def initialize(stdout, tracker, options)
      @duration = options[:duration]
      @progress = options[:callback]
      @phase = options[:phase]
      @detail = options[:detail]
      @tracker = tracker
      @errors = Queue.new
      @thread = start_reader(stdout)
    end

    def wait_for_process(wait_thr)
      loop do
        unless @errors.empty?
          @tracker.terminate_group(wait_thr.pid, wait_thr)
          return wait_thr.value
        end
        return wait_thr.value unless wait_thr.alive?

        wait_thr.join(0.02)
      end
    end

    def join
      @thread.join
    end

    def error
      return nil if @errors.empty?

      @errors.pop
    end

    private

    def start_reader(stdout)
      thread = Thread.new { read_lines(stdout) }
      thread.report_on_exception = false if thread.respond_to?(:report_on_exception=)
      thread
    end

    def read_lines(stdout)
      failed = false
      stdout.each_line do |line|
        @tracker.check!
        next if failed

        fraction = parse_progress(line)
        next unless fraction

        begin
          @progress.call(@phase, fraction, @detail)
        rescue StandardError, Interrupt => e
          @errors << e
          failed = true
        end
      end
    rescue Interrupt, IOError
      nil
    end

    def parse_progress(line)
      return nil unless @duration&.positive?

      match = line.match(/\Aout_time_us=(\d+)/)
      return clamp((match[1].to_i / 1_000_000.0) / @duration) if match

      match = line.match(/\Aout_time=(\d+):(\d+):(\d+(?:\.\d+)?)/)
      return nil unless match

      seconds = (match[1].to_i * 3600) + (match[2].to_i * 60) + match[3].to_f
      clamp(seconds / @duration)
    end

    def clamp(value)
      [[value, 0.0].max, 1.0].min
    end
  end
end
