# frozen_string_literal: true

module MediaCompressor
  # File format knowledge shared by the planner, encoder and verifier.
  module Formats
    VIDEO_EXTENSIONS = %w[
      .3g2 .3gp .asf .avi .divx .dv .f4v .flv .m2ts .m4v .mkv .mov .mp4
      .mpeg .mpg .mts .ogv .qt .rm .rmvb .vob .webm .wmv
    ].freeze

    AUDIO_EXTENSIONS = %w[
      .aif .aifc .aiff .caf .rf64 .w64 .wave .wav
    ].freeze

    IMAGE_EXTENSIONS = %w[
      .bmp .jpe .jpeg .jfif .jpg .png .tif .tiff
    ].freeze

    RAW_EXTENSIONS = %w[
      .3fr .arw .cr2 .cr3 .dcr .dng .erf .fff .iiq .k25 .kdc .mef .mos
      .nef .nrw .orf .pef .raf .raw .rw2 .rwl .srw .x3f
    ].freeze

    COMPRESSED_EXTENSIONS = %w[
      .aac .ape .avif .flac .gif .heic .heif .m4a .mka .mp3 .mpc .oga
      .ogg .opus .webp .wma .wv
    ].freeze

    # Audio codecs that can be copied into MP4 without re-encoding.
    MP4_AUDIO_COPY_CODECS = %w[aac ac3 alac eac3 mp3].freeze

    # Lossless audio codecs that are re-encoded to ALAC when MP4 does not
    # accept them directly. ALAC keeps the audio lossless.
    LOSSLESS_AUDIO_CODECS = %w[alac ape dts-hd-ma flac mlp mp4als ralf truehd wmalossless wavpack tta].freeze

    EFFICIENT_VIDEO_CODECS = %w[av1 hevc].freeze
    APPLE_HEVC_PIX_FMTS = %w[yuv420p yuv420p10le].freeze

    module_function

    def category(path)
      ext = File.extname(path).downcase
      return :video if VIDEO_EXTENSIONS.include?(ext)
      return :audio if AUDIO_EXTENSIONS.include?(ext)
      return :image if IMAGE_EXTENSIONS.include?(ext)
      return :raw if RAW_EXTENSIONS.include?(ext)
      return :compressed if COMPRESSED_EXTENSIONS.include?(ext)

      nil
    end

    def audio_mode_for(codec)
      return :copy if MP4_AUDIO_COPY_CODECS.include?(codec)
      return :alac if lossless_audio_codec?(codec)

      :aac
    end

    def audio_output_codecs(codecs)
      codecs.map do |codec|
        case audio_mode_for(codec)
        when :copy then codec
        when :alac then 'alac'
        else 'aac'
        end
      end
    end

    def audio_mode(codecs)
      return :none if codecs.empty?

      modes = codecs.map { |codec| audio_mode_for(codec) }.uniq
      modes.length == 1 ? modes.first : :mixed
    end

    def lossless_audio_codec?(codec)
      return false if unsupported_pcm?(codec)

      LOSSLESS_AUDIO_CODECS.include?(codec) || codec.to_s.start_with?('pcm_')
    end

    def unsupported_pcm?(codec)
      float_pcm?(codec) || pcm64?(codec)
    end

    def float_pcm?(codec)
      codec.to_s.match?(/\Apcm_f/)
    end

    def pcm32?(codec)
      codec.to_s.match?(/\Apcm_[su]32/)
    end

    def pcm64?(codec)
      codec.to_s.match?(/\Apcm_[su]64/)
    end

    def all_pcm?(codecs)
      codecs = Array(codecs)
      !codecs.empty? && codecs.all? { |codec| codec.to_s.start_with?('pcm_') }
    end

    def missing_audio_codec?(codecs)
      Array(codecs).any? { |codec| codec.to_s.empty? }
    end

    def video_transparent?(info)
      return true if info[:video_alpha]

      Array(info[:video_pix_fmts]).any? { |fmt| VideoPixelFormats.transparent_pix_fmt?(fmt) }
    end

    def efficient_video_codec?(codec)
      EFFICIENT_VIDEO_CODECS.include?(codec)
    end

    def human_size(bytes)
      size = bytes.to_f
      units = %w[B KB MB GB TB PB]
      unit = 0
      while size >= 1024 && unit < units.length - 1
        size /= 1024.0
        unit += 1
      end
      return "#{size.to_i} B" if unit.zero?

      "#{size.round(1)} #{units[unit]}"
    end

    def savings_percent(source_bytes, target_bytes)
      return 0.0 if source_bytes.to_f.zero?

      (1 - (target_bytes.to_f / source_bytes)) * 100
    end
  end
end
