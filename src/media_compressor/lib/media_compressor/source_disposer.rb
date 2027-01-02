# frozen_string_literal: true

module MediaCompressor
  # Moves a converted source to Trash with identity validation and rollback.
  class SourceDisposer
    def initialize(trash)
      @trash = trash
    end

    def dispose(path, signature, fingerprint = nil, metadata = nil, ancestry = nil)
      transaction = prepare_dispose(path, signature, fingerprint, metadata, ancestry)
      transaction.commit
      transaction.cleanup
      transaction
    end

    def prepare_dispose(path, signature, fingerprint = nil, metadata = nil, ancestry = nil)
      state = { backup: Recovery.backup_path(path, 'src'), recovery: nil, staging: nil,
                signature: signature, fingerprint: fingerprint, metadata: metadata, ancestry: ancestry }
      prepared = false
      Thread.handle_interrupt(Object => :never) do
        verify_link_support(path)
        state[:metadata] ||= capture_metadata(path)
        state[:fingerprint] = Recovery.fingerprint(path) if state[:fingerprint].to_s.empty?
        raise CommandError, "source changed during conversion: #{path}" if state[:fingerprint].to_s.empty?

        displace(path, state[:backup])
        verify_path(state[:backup], path, state)
        state[:recovery] = Recovery.link(state[:backup], 'rec')
        raise CommandError, "source changed during conversion: #{path}" unless Recovery.restore(path, [state[:backup]])

        transaction = source_transaction(path, state)
        prepared = true
        transaction
      ensure
        SourceRollback.new(path, state).run unless prepared
      end
    end

    private

    def source_transaction(path, state)
      Transaction.new(
        commit: -> { commit_source(path, state) },
        cleanup: -> { Recovery.delete(state[:recovery]) },
        rollback: -> { SourceRollback.new(path, state).run },
        verify: -> { verify_path(state[:recovery], path, state) }
      )
    end

    def commit_source(path, state)
      verify_path(path, path, state)
      staging = Recovery.staging_path(path)
      state[:staging] = staging
      File.rename(path, staging)
      verify_path(staging, path, state)
      Thread.handle_interrupt(Interrupt => :immediate) { @trash.move(staging) }
      Recovery.cleanup_staging(staging)
      state[:staging] = nil
    rescue Errno::ENOENT
      raise CommandError, "source changed during conversion: #{path}"
    end

    def verify_path(candidate, path, state)
      return if DirectoryAncestry.valid?(path, state[:ancestry]) && matches_file?(candidate, state)

      raise CommandError, "source changed during conversion: #{path}"
    end

    def matches_file?(candidate, state)
      SourceState.target_signature(candidate) == state[:signature] &&
        state[:metadata].matches?(candidate) &&
        Fingerprint.matches?(candidate, state[:fingerprint], preserve_atime: true)
    end

    def capture_metadata(path)
      FileMetadata.new(path)
    rescue Errno::ENOENT
      raise CommandError, "source changed during conversion: #{path}"
    end

    def verify_link_support(path)
      Recovery.verify_link_support(path)
    rescue Errno::ENOENT
      raise CommandError, "source changed during conversion: #{path}"
    end

    def displace(path, backup)
      File.rename(path, backup)
    rescue Errno::ENOENT
      raise CommandError, "source changed during conversion: #{path}"
    end
  end
end
