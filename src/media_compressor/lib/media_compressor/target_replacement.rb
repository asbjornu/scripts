# frozen_string_literal: true

module MediaCompressor
  # Shared guards for target replacement operations.
  module TargetReplacementGuards
    private

    def ensure_ancestry!
      raise CommandError, "source changed during conversion: #{@plan.source}" unless
        DirectoryAncestry.valid?(@target, @plan.source_ancestry)
    end

    def target_exists?(path)
      File.exist?(path) || File.symlink?(path)
    end
  end

  # Prepares, commits, and rolls back replacement of an existing target.
  class TargetReplacement
    include TargetReplacementGuards

    def initialize(trash, plan, temp)
      @trash = trash
      @plan = plan
      @temp = temp
      @target = plan.target
      @installed = SourceState.target_signature(temp)
      @installed_fingerprint = Recovery.fingerprint(temp, preserve_atime: true)
      @installed_metadata = FileMetadata.new(temp)
      @target_fingerprint = plan.target_fingerprint
      @target_metadata = plan.target_metadata || FileMetadata.new(@target)
      @backup = @recovery = nil
    end

    def prepare
      prepared = false
      Thread.handle_interrupt(Object => :never) do
        prepare_replacement
        transaction = build_transaction
        prepared = true
        transaction
      ensure
        TargetRollback.new(@target, rollback_details({ hold: nil })).run unless prepared
      end
    end

    private

    def prepare_replacement
      raise CommandError, "temporary output changed during conversion: #{@temp}" if @installed_fingerprint.to_s.empty?

      @target_fingerprint ||= Recovery.fingerprint(@target, preserve_atime: true)
      raise CommandError, "target changed during conversion: #{@target}" if @target_fingerprint.to_s.empty?

      ensure_ancestry!
      Recovery.verify_link_support(@target)
      @backup = Recovery.backup_path(@target, 'bak')
      File.rename(@target, @backup)
      verify_original!(@backup)
      @recovery = Recovery.link(@backup, 'rec')
      Recovery.delete(@backup)
      File.link(@temp, @target)
    rescue Errno::EEXIST
      raise CommandError, "target appeared during conversion: #{@target}"
    rescue Errno::ENOENT
      raise CommandError, "target changed during conversion: #{@target}"
    end

    def build_transaction
      state = {}
      Transaction.new(
        commit: -> { commit_replacement(state) },
        cleanup: -> { Recovery.delete(@recovery) },
        rollback: -> { TargetRollback.new(@target, rollback_details(state)).run },
        verify: -> { verify_committed! }
      )
    end

    def verify_committed!
      ensure_ancestry!
      verify_installed_target!
      verify_original!(@recovery)
    end

    def verify_installed_target!
      raise CommandError, "target changed during conversion: #{@target}" unless
        target_exists?(@target) && installed_intact?(@target)
    end

    def commit_replacement(state)
      ensure_ancestry!
      verify_installed_target!
      hold = Recovery.backup_path(@target, 'swap')
      File.rename(@target, hold)
      state[:hold] = hold
      staging = Recovery.staging_path(@target)
      state[:staging] = staging
      File.link(@recovery, staging)
      verify_original!(staging)
      Thread.handle_interrupt(Interrupt => :immediate) { @trash.move(staging) }
      Recovery.cleanup_staging(staging)
      state[:staging] = nil
      restore_installed_target(hold)
      state[:hold] = nil
    rescue SystemCallError => e
      raise CommandError, "could not replace target #{@target}: #{e.message}"
    end

    def verify_original!(path)
      return if SourceState.target_signature(path) == @plan.target_signature &&
                @target_metadata.matches?(path) &&
                Fingerprint.matches?(path, @target_fingerprint, preserve_atime: true)

      raise CommandError, "target changed during conversion: #{@target}"
    end

    def restore_installed_target(hold)
      ensure_ancestry!
      raise CommandError, "target changed during conversion: #{@target}" unless installed_intact?(hold)

      File.link(hold, @target)
      File.delete(hold)
    end

    def rollback_details(state)
      { backup: @backup, recovery: @recovery, installed: @installed,
        installed_fingerprint: @installed_fingerprint,
        installed_metadata: @installed_metadata, state: state }
    end

    def installed_intact?(path)
      SourceState.target_signature(path) == @installed &&
        @installed_metadata.matches?(path) &&
        Fingerprint.matches?(path, @installed_fingerprint, preserve_atime: true)
    end
  end
end
