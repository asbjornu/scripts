# frozen_string_literal: true

module MediaCompressor
  # Commits target installation and source disposal as one recoverable transaction.
  class Finalizer
    def initialize(options, installer, disposer, cancellation)
      @options = options
      @installer = installer
      @disposer = disposer
      @cancellation = cancellation
    end

    def finalize(plan, temp, metadata, source)
      target_size = nil
      install_transaction = nil
      source_transaction = nil
      completed = false
      Thread.handle_interrupt(Object => :never) do
        @cancellation.check!
        ensure_source_unchanged!(plan, source[:state])
        metadata.apply(temp)
        target_size = File.size(temp)
        @cancellation.check!
        ensure_source_unchanged!(plan, source[:state])
        install_transaction = @installer.prepare_install(plan, temp)
        @cancellation.check!
        source_transaction = prepare_source(plan, source, metadata)
        @cancellation.check!
        commit_transactions(install_transaction, source_transaction)
        completed = true
        Result.new(
          plan: plan,
          status: :converted,
          target: plan.target,
          source_size: metadata.size,
          target_size: target_size,
          message: plan.note
        )
      ensure
        rollback_transactions(source_transaction, install_transaction) unless completed
      end
    end

    private

    def prepare_source(plan, source, metadata)
      return if @options.keep_originals || plan.in_place

      @disposer.prepare_dispose(
        plan.source, source[:signature], source[:fingerprint], metadata, plan.source_ancestry
      )
    end

    def commit_transactions(install_transaction, source_transaction)
      install_transaction.commit
      source_transaction&.commit
      install_transaction.verify
      source_transaction&.verify
      install_transaction.cleanup
      source_transaction&.cleanup
    end

    def rollback_transactions(source_transaction, install_transaction)
      error = collect_rollback_error(error) { source_transaction&.rollback }
      error = collect_rollback_error(error) { install_transaction&.rollback }
      raise error if error
    end

    def collect_rollback_error(existing, &block)
      block.call
      existing
    rescue StandardError => e
      existing || e
    end

    def ensure_source_unchanged!(plan, source_state)
      raise CommandError, "source changed during conversion: #{plan.source}" unless
        DirectoryAncestry.valid?(plan.source, plan.source_ancestry)

      current = SourceState.signature(plan.source)
      return if current == source_state.signature

      metadata = plan.source_metadata
      return if SourceState.same_content_signature?(current, source_state.signature) &&
                metadata&.matches?(plan.source) == true &&
                metadata.volatile_xattrs_changed?(plan.source) == true

      raise CommandError, "source changed during conversion: #{plan.source}"
    end
  end
end
