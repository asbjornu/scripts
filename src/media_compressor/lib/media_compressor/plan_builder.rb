# frozen_string_literal: true

module MediaCompressor
  # Raised when source metadata no longer matches the source signature.
  class SourceChangedDuringPlanning < StandardError; end

  # Builds plans and probes media for the planner.
  class PlanBuilder
    def initialize(options, probe, metadata = {})
      @options = options
      @probe = probe
      @metadata = metadata || {}
      @metadata_mutex = Mutex.new
    end

    def metadata(path)
      existing = @metadata_mutex.synchronize { @metadata[path] }
      return existing unless existing.nil?

      created = FileMetadata.new(path)
      @metadata_mutex.synchronize { @metadata[path] ||= created }
    end

    def target(path, category)
      target = Paths.output_target(path, category)
      return target unless @options.keep_originals && Paths.in_place?(path, target)

      Paths.compressed_target(path)
    end

    def build(path, target, category, kind, attributes = {})
      ancestry = attributes[:source_ancestry]
      raise SourceChangedDuringPlanning unless DirectoryAncestry.valid?(path, ancestry)

      target_signature, target_plan_signature = SourceState.target_signatures(target)
      target_metadata = FileMetadata.new(target) if target_signature
      source_signature = attributes[:source_signature] || SourceState.signature(path)
      source_metadata = attributes[:source_metadata] || FileMetadata.new(path)
      raise SourceChangedDuringPlanning unless valid_source_signature?(source_signature, source_metadata, path)

      Plan.new(
        source: path,
        target: target,
        category: category,
        kind: kind,
        source_size: File.size(path),
        in_place: Paths.in_place?(path, target),
        note: attributes[:note],
        source_signature: source_signature,
        target_signature: target_signature,
        target_plan_signature: target_plan_signature,
        target_fingerprint: attributes[:target_fingerprint],
        source_metadata: source_metadata,
        target_metadata: target_metadata,
        source_ancestry: ancestry
      )
    end

    def valid_source_signature?(signature, metadata, path)
      return false if signature.nil? || metadata.nil?
      return true if metadata.signature == signature

      SourceState.same_content_signature?(metadata.signature, signature) &&
        metadata.matches?(path) &&
        metadata.volatile_xattrs_changed?(path)
    end

    def source_signature_unchanged?(signature, path, metadata, ancestry = nil)
      DirectoryAncestry.valid?(path, ancestry) &&
        valid_source_signature?(SourceState.signature(path), metadata, path) &&
        SourceState.same_content_signature?(signature, SourceState.signature(path))
    end

    def probe_video(path)
      @probe.video(path, scan_packets: false)
    rescue ProbeError => e
      e.message
    end

    def probe_audio(path)
      @probe.audio(path, scan_packets: false)
    rescue ProbeError => e
      e.message
    end
  end
end
