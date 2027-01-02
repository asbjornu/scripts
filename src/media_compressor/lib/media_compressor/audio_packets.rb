# frozen_string_literal: true

require 'json'

module MediaCompressor
  # Reads audio packet sizes from ffprobe to validate incomplete PCM tails.
  class AudioPackets
    def initialize(ffprobe_path, subprocess: SubprocessRunner.new)
      @ffprobe = ffprobe_path
      @subprocess = subprocess
    end

    def sizes(path)
      stdout, stderr, status = WavRepair.with_source(path) do |source|
        @subprocess.capture3(
          [@ffprobe, '-v', 'error', '-select_streams', 'a:0',
           '-show_entries', 'packet=size', '-of', 'json', source]
        )
      end
      raise ProbeError, TerminalText.scrub(stderr).strip unless status.success?

      data = JSON.parse(stdout, allow_duplicate_key: true)
      Array(data['packets']).map { |packet| packet['size'].to_i }
    rescue JSON::ParserError => e
      raise ProbeError, "Could not parse ffprobe output: #{e.message}"
    rescue SystemCallError => e
      raise ProbeError, e.message
    end
  end
end
