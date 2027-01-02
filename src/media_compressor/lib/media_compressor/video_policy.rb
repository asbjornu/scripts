# frozen_string_literal: true

module MediaCompressor
  # Decides how a probed video should be converted.
  class VideoPolicy
    Decision = Struct.new(:kind, :note, :skip, keyword_init: true)

    def initialize(options, _path)
      @options = options
    end

    def decide(info)
      rejection = rejection(info)
      return rejection if rejection
      return encode(info) if @options.reencode
      return decide_efficient(info) if Formats.efficient_video_codec?(info[:video_codec])
      return decide_h264(info) if info[:video_codec] == 'h264'
      return decide_same_codec(info) if info[:video_codec] == @options.video_codec

      encode(info)
    end

    private

    def rejection(info)
      return skip('no video stream') if info[:video_codec].nil?
      return skip('multiple video streams') if info[:video_streams] > 1
      return skip('subtitle streams are not preserved') if info[:subtitles].positive?
      return skip('attached pictures are not preserved') if info[:attached_pictures].to_i.positive?
      return skip('attachment or data streams are not preserved') if info[:unsupported_streams].to_i.positive?
      return skip_unsupported_audio(info) if unsupported_audio?(info)

      nil
    end

    def unsupported_audio?(info)
      Formats.missing_audio_codec?(info[:audio_codecs]) ||
        float_pcm_audio?(info) || pcm64_audio?(info) || alac_precision_unsupported?(info)
    end

    def skip_unsupported_audio(info)
      return skip('audio codec is not supported') if Formats.missing_audio_codec?(info[:audio_codecs])
      return skip('floating-point PCM audio cannot be stored losslessly in MP4') if float_pcm_audio?(info)
      return skip('64-bit PCM audio cannot be stored losslessly in MP4') if pcm64_audio?(info)

      skip('lossless audio bit depth cannot be preserved by ALAC')
    end

    def decide_efficient(info)
      return skip("#{codec_label(info[:video_codec])} is already more efficient than H.264") if @options.video_codec == 'h264'
      return skip("#{codec_label(info[:video_codec])} with compatible audio is already efficient") if audio_compatible?(info)

      remux(info, info[:video_codec])
    end

    def decide_h264(info)
      return decide_same_codec(info) if @options.video_codec == 'h264'
      return skip('H.264 video is already compressed') if audio_compatible?(info)

      remux(info, info[:video_codec])
    end

    def decide_same_codec(info)
      return skip("video is already #{codec_label(@options.video_codec)}") if audio_compatible?(info)

      remux(info, @options.video_codec)
    end

    def encode(info)
      return skip('transparent video cannot be preserved by lossy MP4 encoding') if Formats.video_transparent?(info)
      return skip('video bit depth cannot be preserved by Apple-compatible HEVC 4:2:0 output') if
        @options.video_codec == 'hevc' && VideoPixelFormats.hevc_pix_fmt(info[:video_pix_fmts]).nil?
      return skip('video bit depth cannot be preserved by H.264 8-bit output') if
        @options.video_codec == 'h264' && VideoPixelFormats.deeper_than_eight_bit?(info[:video_pix_fmts])

      Decision.new(kind: :video_encode, note: note(info, @options.video_codec))
    end

    def remux(info, target_video_codec)
      Decision.new(kind: :video_remux, note: note(info, target_video_codec))
    end

    def float_pcm_audio?(info)
      info[:audio_codecs].any? { |codec| Formats.float_pcm?(codec) }
    end

    def pcm64_audio?(info)
      info[:audio_codecs].any? { |codec| Formats.pcm64?(codec) }
    end

    def alac_precision_unsupported?(info)
      depths = info[:audio_bit_depths] || []
      info[:audio_codecs].each_with_index.any? do |codec, index|
        next false unless Formats.audio_mode_for(codec) == :alac

        depth = depths[index]
        depth.nil? || depth > 24
      end
    end

    def audio_compatible?(info)
      %i[copy none].include?(Formats.audio_mode(info[:audio_codecs]))
    end

    def skip(message)
      Decision.new(skip: message)
    end

    def note(info, target_video_codec)
      "#{source_label(info)} -> #{target_label(info, target_video_codec)}"
    end

    def source_label(info)
      "#{codec_label(info[:video_codec])}/#{audio_label(info[:audio_codecs])}"
    end

    def target_label(info, target_video_codec)
      target_audio = Formats.audio_output_codecs(info[:audio_codecs]).map { |codec| codec_label(codec) }.join('+')
      target_audio = 'no audio' if target_audio.empty?
      "#{codec_label(target_video_codec)}/#{target_audio}"
    end

    def audio_label(codecs)
      return 'no audio' if codecs.empty?

      codecs.map { |codec| codec_label(codec) }.join('+')
    end

    def codec_label(codec)
      return 'H.264' if codec == 'h264'
      return 'no video' if codec.nil?

      codec.upcase
    end
  end
end
