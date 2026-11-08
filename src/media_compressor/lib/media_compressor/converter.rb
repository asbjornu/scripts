# frozen_string_literal: true

require 'fileutils'
require 'securerandom'

module MediaCompressor
  # The outcome of processing one plan.
  Result = Struct.new(
    :plan, :status, :target, :source_size, :target_size, :message,
    keyword_init: true
  )

  # Orchestrates encoding, verification and replacement of one file.
  class Converter
    def initialize(options, probe, paths, log: nil, tracker: ProcessTracker.new)
      @options = options
      @encoder = Encoder.new(options, probe, paths, log: log, tracker: tracker)
      @verifier = Verifier.new(options, probe)
      @trash = Trash.new(tracker: tracker)
      @installer = TargetInstaller.new(options, trash: @trash)
      @disposer = SourceDisposer.new(@trash)
      @cancellation = Cancellation.new
      @finalizer = Finalizer.new(options, @installer, @disposer, @cancellation)
      @verified_directories = {}
    end

    def convert(plan, progress = nil)
      source_size = plan.source_size
      temp_dir = nil
      temp = nil
      fingerprint_target!(plan, progress) if plan.target_signature
      snapshot = SourceSnapshot.new(plan, @options)
      snapshot.validate_plan!
      metadata = plan.source_metadata || FileMetadata.new(plan.source)
      source = snapshot.capture
      snapshot.ensure_matches!(source)
      source_size = metadata.size
      @cancellation.check!
      verify_destination!(plan.target)
      temp_dir = temp_directory(plan.target)
      Dir.mkdir(temp_dir, 0o700)
      Recovery.prepare_private_directory(temp_dir)
      temp = File.join(temp_dir, "output#{File.extname(plan.target)}")
      @encoder.encode(plan, temp, progress)
      @cancellation.check!
      return not_smaller(plan, temp, source_size) if File.size(temp) >= source_size

      progress&.call(:verifying, nil, 'verifying')
      @verifier.verify(plan, temp)
      @cancellation.check!
      progress&.call(:finalizing, nil, 'finalizing')
      @finalizer.finalize(plan, temp, metadata, source)
    rescue StandardError => e
      Result.new(plan: plan, status: :failed, source_size: source_size, message: e.message)
    ensure
      Thread.handle_interrupt(Object => :never) { delete_temp(temp_dir) }
    end

    def request_cancel
      @cancellation.cancel!
      @encoder.request_cancel
    end

    def finish_cancel
      @encoder.finish_cancel
    end

    def cancel_requested?
      @cancellation.cancelled?
    end

    private

    def fingerprint_target!(plan, progress)
      progress&.call(:fingerprinting, nil, 'fingerprinting')
      PlanFingerprints.new([plan]).apply
      raise CommandError, "target changed during conversion: #{plan.target}" if plan.target_fingerprint.to_s.empty?
    end

    def not_smaller(plan, temp, source_size)
      target_size = File.size(temp)
      Result.new(
        plan: plan,
        status: :skipped,
        source_size: source_size,
        target_size: target_size,
        message: 'output is not smaller; original kept'
      )
    end

    def verify_destination!(target)
      directory = File.dirname(target)
      return if @verified_directories[directory]

      Recovery.verify_directory_link_support(directory)
      @verified_directories[directory] = true
    end

    def temp_directory(target)
      File.join(File.dirname(target), ".mc-#{Process.pid}-#{SecureRandom.hex(8)}.tmp")
    end

    def delete_temp(path)
      return unless path && File.exist?(path)

      FileUtils.remove_entry(path)
    rescue SystemCallError => e
      warn TerminalText.sanitize("Could not remove temporary path #{path}: #{e.message}")
    end
  end
end
