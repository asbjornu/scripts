# frozen_string_literal: true

require 'json'

module MediaCompressor
  # Parses ffprobe output into normalized media information.
  class ProbeParser
    include StreamClassifier
    include ProbeParsing

    def initialize(ffprobe_path, subprocess: SubprocessRunner.new)
      @ffprobe = ffprobe_path
      @subprocess = subprocess
      @packets = PacketDurations.new(ffprobe_path, subprocess: subprocess)
    end

    def packet_duration(path, kind, track_index)
      @packets.for_track(path, kind, track_index)
    end

    def audio_sample_count(path, track_index)
      stdout, stderr, status = WavRepair.with_source(path) do |source|
        @subprocess.capture3(
          [@ffprobe, '-v', 'error', '-select_streams', "a:#{track_index}",
           '-show_entries', 'frame=nb_samples', '-of', 'csv=p=0', source]
        )
      end
      raise ProbeError, TerminalText.scrub(stderr).strip unless status.success?

      samples = stdout.each_line.sum do |line|
        fields = line.strip.split(',')
        fields.empty? ? 0 : fields.last.to_i
      end
      samples.positive? ? samples : nil
    rescue SystemCallError => e
      raise ProbeError, e.message
    end

    def video(path, scan_packets: true)
      data = ffprobe_json(path)
      streams = Array(data['streams'])
      videos = streams.select { |stream| video_stream?(stream) }
      audios = streams.select { |stream| stream['codec_type'] == 'audio' }
      {
        video_codec: codec_name(videos),
        video_streams: videos.length,
        audio_codecs: audio_codecs(audios),
        audio_profiles: audio_profiles(audios),
        audio_streams: audios.length,
        subtitles: subtitle_count(streams),
        attached_pictures: attached_picture_count(streams),
        unsupported_streams: unsupported_stream_count(streams),
        duration: duration(data, videos),
        video_durations: stream_durations(path, videos, scan_packets: scan_packets),
        audio_durations: stream_durations(path, audios, scan_packets: scan_packets),
        video_frame_durations: videos.map { |stream| frame_duration(stream) },
        audio_sample_rates: audio_sample_rates(audios),
        audio_channels: audio_channels(audios),
        audio_channel_layouts: audio_channel_layouts(audios),
        audio_bit_depths: audio_bit_depths(audios),
        video_pix_fmts: videos.map { |stream| stream['pix_fmt'] },
        video_alpha: transparent_video?(videos)
      }
    end

    def audio(path, scan_packets: true)
      data = ffprobe_json(path)
      streams = Array(data['streams'])
      audios = streams.select { |stream| stream['codec_type'] == 'audio' }
      first = audios.first || {}
      {
        audio_codecs: audio_codecs(audios),
        audio_profiles: audio_profiles(audios),
        audio_streams: audios.length,
        sample_rate: first['sample_rate'].to_i,
        channels: first['channels'].to_i,
        channel_layout: first['channel_layout'],
        duration: duration(data, audios),
        attached_pictures: attached_picture_count(streams),
        unsupported_streams: streams.count { |stream| stream['codec_type'] != 'audio' },
        audio_durations: stream_durations(path, audios, scan_packets: scan_packets),
        audio_sample_rates: audio_sample_rates(audios),
        audio_bit_depths: audio_bit_depths(audios)
      }
    end
  end
end
