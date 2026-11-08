# frozen_string_literal: true

module MediaCompressor
  # Wraps media probing and caches results per file state.
  class Probe
    def initialize(ffprobe_path, sips_path, tracker: ProcessTracker.new)
      @subprocess = SubprocessRunner.new(tracker)
      @parser = ProbeParser.new(ffprobe_path, subprocess: @subprocess)
      @audio_packets = AudioPackets.new(ffprobe_path, subprocess: @subprocess)
      @sips = sips_path
      @cache = {}
      @cache_mutex = Mutex.new
    end

    def video(path, scan_packets: true)
      kind = scan_packets ? :video : :video_metadata
      cached(kind, path) { @parser.video(path, scan_packets: scan_packets) }
    end

    def audio(path, scan_packets: true)
      kind = scan_packets ? :audio : :audio_metadata
      cached(kind, path) { @parser.audio(path, scan_packets: scan_packets) }
    end

    def image(path)
      cached(:image, path) { probe_image(path) }
    end

    def audio_packet_sizes(path)
      @audio_packets.sizes(path)
    end

    def track_packet_duration(path, kind, track_index)
      cached([:packet_duration, kind, track_index], path) do
        @parser.packet_duration(path, kind, track_index)
      end
    end

    def audio_sample_count(path, track_index = 0)
      cached([:audio_samples, track_index], path) do
        @parser.audio_sample_count(path, track_index)
      end
    end

    private

    def cached(kind, path)
      key = [kind, path, SourceState.signature(path)]
      value = @cache_mutex.synchronize { @cache[key] }
      return value unless value.nil?

      value = yield
      @cache_mutex.synchronize { @cache[key] = value }
      value
    end

    def probe_image(path)
      stdout, stderr, status = @subprocess.capture3(
        [@sips, '-g', 'format', '-g', 'pixelWidth', '-g', 'pixelHeight', '-g', 'hasAlpha', path]
      )
      raise ProbeError, TerminalText.scrub(stderr).strip unless status.success?

      parse_sips(stdout)
    end

    def parse_sips(output)
      values = output.lines.each_with_object({}) do |line, result|
        match = line.chomp.match(/\A\s*([^:]+):\s*(.*)\z/)
        result[match[1]] = match[2] if match
      end
      { format: values['format'], width: values['pixelWidth'].to_i,
        height: values['pixelHeight'].to_i, alpha: values['hasAlpha'] }
    end
  end
end
