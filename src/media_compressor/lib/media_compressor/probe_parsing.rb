# frozen_string_literal: true

module MediaCompressor
  # Shared ffprobe output parsing and error classification.
  module ProbeParsing
    UNSUPPORTED_MEDIA_ERROR = /Invalid data found when processing input|no 'data' tag found|too short LIST tag|Failed to find two consecutive MPEG audio frames/i.freeze

    private

    def ffprobe_json(path)
      source = path
      stdout, stderr, status = WavRepair.with_source(path) do |effective|
        source = effective
        @subprocess.capture3(
          [@ffprobe, '-v', 'error', '-print_format', 'json', '-show_format', '-show_streams', effective]
        )
      end
      message = TerminalText.scrub(stderr).strip
      message = message.sub(source, path) if source != path
      raise UnsupportedMediaError, message if !status.success? && UNSUPPORTED_MEDIA_ERROR.match?(message)
      raise ProbeError, message unless status.success?

      JSON.parse(stdout, allow_duplicate_key: true)
    rescue JSON::ParserError => e
      raise ProbeError, "Could not parse ffprobe output: #{e.message}"
    rescue SystemCallError => e
      raise ProbeError, e.message
    end

    def stream_durations(path, streams, scan_packets: true)
      packets = nil
      streams.map do |stream|
        value = positive_duration(stream['duration'])
        if value.nil? && scan_packets
          packets ||= @packets.for_media(path)
          value = packets[stream['index'].to_i]
          raise ProbeError, "Could not determine duration for stream #{stream['index'].inspect}" if value.nil?
        end
        value
      end
    end

    def positive_duration(value)
      return nil if value.nil?

      seconds = if value.is_a?(Numeric)
                  value.to_f
                elsif value.to_s.match?(/\A\d+:\d{2}:\d{2}/)
                  hours, minutes, seconds = value.to_s.split(':').map(&:to_f)
                  (hours * 3600) + (minutes * 60) + seconds
                else
                  value.to_f
                end
      seconds.positive? ? seconds : nil
    end

    def frame_duration(stream)
      rate = stream['avg_frame_rate'] || stream['r_frame_rate']
      return nil unless rate&.include?('/')

      numerator, denominator = rate.split('/').map(&:to_i)
      return nil unless numerator.positive? && denominator.positive?

      denominator.to_f / numerator
    end

    def duration(data, streams)
      value = data.dig('format', 'duration')
      value ||= streams.map { |stream| stream['duration'] }.compact.first
      value.to_f
    end
  end
end
