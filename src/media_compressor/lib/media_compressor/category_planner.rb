# frozen_string_literal: true

module MediaCompressor
  # Plans conversions for individual media categories.
  class CategoryPlanner
    def initialize(options, probe, builder)
      @options = options
      @probe = probe
      @builder = builder
    end

    def plan_video(path, target, metadata, ancestry)
      unless @probe
        return @builder.build(path, target, :video, :video_encode,
                              source_metadata: metadata, source_ancestry: ancestry)
      end

      signature = SourceState.signature(path)
      info = @builder.probe_video(path)
      return skip(path, :probe_failed, info) if info.is_a?(String)
      return source_changed_skip(path) unless @builder.source_signature_unchanged?(signature, path, metadata, ancestry)

      decision = VideoPolicy.new(@options, path).decide(info)
      return skip(path, :not_convertible, decision.skip) if decision.skip

      @builder.build(path, target, :video, decision.kind,
                     note: decision.note, source_signature: signature,
                     source_metadata: metadata, source_ancestry: ancestry)
    end

    def plan_audio(path, target, metadata, ancestry)
      unless @probe
        return @builder.build(path, target, :audio, :audio,
                              source_metadata: metadata, source_ancestry: ancestry)
      end

      signature = SourceState.signature(path)
      info = @builder.probe_audio(path)
      return skip(path, :probe_failed, info) if info.is_a?(String)
      return source_changed_skip(path) unless @builder.source_signature_unchanged?(signature, path, metadata, ancestry)

      rejection = AudioRejection.new(path, info).call
      return rejection if rejection

      @builder.build(path, target, :audio, :audio,
                     note: "#{info[:audio_codecs].first} -> FLAC",
                     source_signature: signature, source_metadata: metadata,
                     source_ancestry: ancestry)
    end

    def plan_image(path, target, metadata, ancestry)
      signature = SourceState.signature(path)
      return skip(path, :animated, 'animated PNG; left untouched') if animated_png?(path)
      return skip(path, :multipage_tiff, 'multi-page TIFF; left untouched') if multipage_tiff?(path)
      return source_changed_skip(path) unless @builder.source_signature_unchanged?(signature, path, metadata, ancestry)

      note = "#{File.extname(path).upcase} -> HEIC"
      @builder.build(path, target, :image, :image,
                     note: note, source_signature: signature,
                     source_metadata: metadata, source_ancestry: ancestry)
    end

    private

    def source_changed_skip(path)
      skip(path, :source_changed, 'source changed during planning')
    end

    def animated_png?(path)
      File.extname(path).downcase == '.png' && Paths.animated_png?(path)
    end

    def multipage_tiff?(path)
      %w[.tif .tiff].include?(File.extname(path).downcase) && Paths.multipage_tiff?(path)
    end

    def skip(path, reason, message)
      Skip.new(source: path, reason: reason, message: message)
    end
  end
end
