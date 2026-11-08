# frozen_string_literal: true

module MediaCompressor
  # Classifies ffprobe stream entries.
  module StreamClassifier
    module_function

    def codec_name(streams)
      first = streams.first
      first ? first['codec_name'] : nil
    end

    def audio_codecs(streams)
      streams.map { |stream| audio_codec_name(stream) }
    end

    def audio_codec_name(stream)
      codec = stream['codec_name']
      return 'dts-hd-ma' if codec == 'dts' && dts_hd_master?(stream['profile'])

      codec
    end

    def dts_hd_master?(profile)
      profile.to_s.match?(/dts[- ]?hd.*(?:master|\bma\b)/i)
    end

    def audio_profiles(streams)
      streams.map { |stream| stream['profile'] }
    end

    def audio_sample_rates(streams)
      streams.map { |stream| stream['sample_rate'].to_i }
    end

    def audio_channels(streams)
      streams.map { |stream| stream['channels'].to_i }
    end

    def audio_channel_layouts(streams)
      streams.map { |stream| stream['channel_layout'] }
    end

    def transparent_video?(streams)
      streams.any? { |stream| transparent_video_stream?(stream) }
    end

    def transparent_video_stream?(stream)
      VideoPixelFormats.transparent_pix_fmt?(stream['pix_fmt']) || alpha_mode_tag?(stream)
    end

    def alpha_mode_tag?(stream)
      tags = stream['tags'] || {}
      value = tags.find { |key, _| key.to_s.casecmp('alpha_mode').zero? }&.last
      %w[1 true yes].include?(value.to_s.downcase)
    end

    def subtitle_count(streams)
      streams.count { |stream| stream['codec_type'] == 'subtitle' }
    end

    def attached_picture_count(streams)
      streams.count { |stream| attached_picture?(stream) }
    end

    def unsupported_stream_count(streams)
      streams.count { |stream| !%w[video audio subtitle].include?(stream['codec_type']) }
    end

    def audio_bit_depths(streams)
      streams.map { |stream| audio_bit_depth(stream) }
    end

    def audio_bit_depth(stream)
      raw = stream['bits_per_raw_sample'].to_i
      return raw if raw.positive?

      bits = stream['bits_per_sample'].to_i
      return bits if bits.positive?

      depth_from_codec(stream)
    end

    def depth_from_codec(stream)
      codec = stream['codec_name'].to_s
      match = codec.match(/\Apcm_(?:[su]|f)(\d+)/)
      return match[1].to_i if match
      return 16 if stream['sample_fmt'].to_s.match?(/\As16/)
      return 32 if stream['sample_fmt'].to_s.match?(/\As32/)
      return 8 if stream['sample_fmt'].to_s.start_with?('u8')
      return 64 if stream['sample_fmt'].to_s.match?(/\As64/)

      nil
    end

    def attached_picture?(stream)
      stream['codec_type'] == 'video' && stream.dig('disposition', 'attached_pic').to_i.positive?
    end

    def video_stream?(stream)
      return false unless stream['codec_type'] == 'video'

      stream.dig('disposition', 'attached_pic').to_i.zero?
    end
  end
end
