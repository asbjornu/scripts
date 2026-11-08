# frozen_string_literal: true

module MediaCompressor
  # Installs converted files, preserving displaced targets for recovery.
  class TargetInstaller
    def initialize(options, trash: Trash.new)
      @options = options
      @trash = trash
    end

    def install(plan, temp)
      transaction = prepare_install(plan, temp)
      transaction.commit
      transaction.cleanup
      transaction
    end

    def prepare_install(plan, temp)
      verify_ancestry!(plan)
      if plan.target_signature.nil?
        prepare_new(plan, temp)
      else
        prepare_replacement(plan, temp)
      end
    rescue Errno::EEXIST
      raise CommandError, "target appeared during conversion: #{plan.target}"
    end

    private

    def verify_ancestry!(plan)
      return if DirectoryAncestry.valid?(plan.target, plan.source_ancestry)

      raise CommandError, "source changed during conversion: #{plan.source}"
    end

    def prepare_new(plan, temp)
      raise CommandError, "target appeared during conversion: #{plan.target}" if target_exists?(plan.target)

      installed = SourceState.target_signature(temp)
      installed_fingerprint = Recovery.fingerprint(temp, preserve_atime: true)
      raise CommandError, "temporary output changed during conversion: #{temp}" if installed_fingerprint.to_s.empty?

      installed_metadata = FileMetadata.new(temp)
      verify_ancestry!(plan)
      File.link(temp, plan.target)
      details = { backup: nil, recovery: nil, installed: installed,
                  installed_fingerprint: installed_fingerprint,
                  installed_metadata: installed_metadata, state: {} }
      verify = lambda do
        verify_installed!(plan.target, installed, installed_fingerprint, installed_metadata)
      end
      Transaction.new(
        commit: verify,
        cleanup: -> {},
        rollback: -> { TargetRollback.new(plan.target, details).run },
        verify: verify
      )
    end

    def prepare_replacement(plan, temp)
      TargetReplacement.new(@trash, plan, temp).prepare
    end

    def verify_installed!(target, signature, fingerprint, metadata)
      return if SourceState.target_signature(target) == signature &&
                metadata.matches?(target) &&
                Fingerprint.matches?(target, fingerprint, preserve_atime: true)

      raise CommandError, "target changed during conversion: #{target}"
    end

    def target_exists?(path)
      File.exist?(path) || File.symlink?(path)
    end
  end
end
