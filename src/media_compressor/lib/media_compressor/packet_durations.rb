# frozen_string_literal: true

module MediaCompressor
  # Estimates per-stream durations from packet timestamps.
  class PacketDurations
    def initialize(ffprobe_path, subprocess: SubprocessRunner.new)
      @ffprobe = ffprobe_path
      @subprocess = subprocess
      @cache = {}
    end

    def for_media(path)
      key = [path, SourceState.signature(path)]
      return @cache[key] if @cache.key?(key)

      @cache[key] = read_durations(path)
    end

    def for_track(path, kind, track_index)
      selection = "#{kind == :video ? 'v' : 'a'}:#{track_index}"
      key = [path, SourceState.signature(path), selection]
      return @cache[key] if @cache.key?(key)

      @cache[key] = read_track_duration(path, selection)
    end

    private

    def read_durations(path)
      ranges = {}
      status = WavRepair.with_source(path) { |source| stream_packets(source, ranges) }
      return {} unless status&.success?

      ranges.transform_values { |start, finish| finish - start }
    rescue SystemCallError
      {}
    end

    def read_track_duration(path, selection)
      ranges = {}
      status = WavRepair.with_source(path) { |source| stream_packets(source, ranges, selection) }
      return nil unless status&.success?

      range = ranges.values.first
      range ? range[1] - range[0] : nil
    rescue SystemCallError
      nil
    end

    def stream_packets(path, ranges, selection = nil)
      stderr_reader = nil
      monitor = nil
      begin
        @subprocess.with_process(packet_command(path, selection)) do |stdout, stderr, wait_thr|
          stderr_reader = drain_thread(stderr)
          monitor = monitor_thread(wait_thr)
          stdout.each_line do |line|
            tracker&.check!
            update_range(ranges, line.strip.split(','))
          end
          status = monitor.value
          stderr_reader.join
          tracker&.check!
          status
        end
      ensure
        monitor&.join
        stderr_reader&.join
      end
    end

    def packet_command(path, selection = nil)
      command = [@ffprobe, '-v', 'error']
      command += ['-select_streams', selection] if selection
      command + ['-show_entries', 'packet=stream_index,pts_time,dts_time,duration_time',
                 '-of', 'csv=p=0', path]
    end

    def tracker
      @subprocess.tracker if @subprocess.respond_to?(:tracker)
    end

    def monitor_thread(wait_thr)
      active_tracker = tracker
      thread = Thread.new do
        status = wait_thr.value
        active_tracker&.terminate_group(wait_thr.pid)
        status
      end
      thread.report_on_exception = false if thread.respond_to?(:report_on_exception=)
      thread
    end

    def drain_thread(stream)
      thread = Thread.new do
        stream.each_line { nil }
      rescue IOError
        nil
      end
      thread.report_on_exception = false if thread.respond_to?(:report_on_exception=)
      thread
    end

    def update_range(result, fields)
      return unless fields.length >= 4 && fields[0].match?(/\A\d+\z/)

      index = fields[0].to_i
      time = packet_time(fields[1]) || packet_time(fields[2])
      duration = packet_time(fields[3]) || 0.0
      return unless time

      start, finish = result[index] || [time, time]
      result[index] = [[start, time].min, [finish, time + duration].max]
    end

    def packet_time(value)
      return nil unless value&.match?(/\A-?\d+(?:\.\d+)?\z/)

      value.to_f
    end
  end
end
