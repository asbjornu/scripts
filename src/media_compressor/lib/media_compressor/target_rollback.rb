# frozen_string_literal: true

module MediaCompressor
  # Restores a target and removes an uncommitted converted output.
  class TargetRollback
    def initialize(target, details)
      @target = target
      @backup = details[:backup]
      @recovery = details[:recovery]
      @installed = details[:installed]
      @installed_fingerprint = details[:installed_fingerprint]
      @installed_metadata = details[:installed_metadata]
      @state = details[:state]
    end

    def run
      Thread.handle_interrupt(Object => :never) do
        remove_hold
        remove_staging
        if target_exists?(@target)
          rollback_target_present
        else
          restore_previous
        end
      end
    end

    private

    def remove_staging
      staging = @state[:staging]
      return unless staging

      unless Recovery.exists?(staging)
        Recovery.cleanup_staging(staging)
        @state[:staging] = nil
        return
      end
      return unless identical_recovery_copy?(staging)

      Recovery.delete(staging)
      Recovery.cleanup_staging(staging)
      @state[:staging] = nil
    end

    def identical_recovery_copy?(staging)
      [@backup, @recovery].compact.any? do |candidate|
        Recovery.same_file?(staging, candidate)
      end
    end

    def remove_hold
      hold = @state[:hold]
      return unless hold && Recovery.exists?(hold)

      @state[:hold] = nil
      Recovery.delete(hold) if installed_intact?(hold)
    end

    def rollback_target_present
      if installed_intact?(@target)
        return false unless displace_installed_target

        return restore_previous
      end
      return remove_original_duplicates if original_identical_to_target?

      false
    end

    def original_identical_to_target?
      return false if File.symlink?(@target)

      original = previous_candidate
      original && Recovery.same_file?(@target, original)
    end

    def remove_original_duplicates
      [@backup, @recovery].each { |path| Recovery.delete(path) }
      true
    end

    def displace_installed_target
      displaced = Recovery.backup_path(@target, 'rollback')
      File.rename(@target, displaced)
      unless installed_intact?(displaced)
        Recovery.restore(@target, [displaced])
        return false
      end
      Recovery.delete(displaced)
      true
    rescue Errno::ENOENT
      true
    end

    def restore_previous
      candidate = previous_candidate
      return false unless candidate
      return false if target_exists?(@target)
      return false unless Recovery.restore(@target, [candidate])

      Recovery.delete(@backup)
      Recovery.delete(@recovery)
      consume_staging_candidate(candidate)
      true
    end

    def consume_staging_candidate(candidate)
      return unless @state[:staging] && candidate == @state[:staging]

      Recovery.cleanup_staging(@state[:staging])
      @state[:staging] = nil
    end

    def previous_candidate
      [@recovery, @backup, @state[:staging]].compact.find { |path| Recovery.real_file?(path) }
    end

    def installed_intact?(path)
      SourceState.target_signature(path) == @installed &&
        (@installed_metadata.nil? || @installed_metadata.matches?(path)) &&
        Fingerprint.matches?(path, @installed_fingerprint, preserve_atime: true, interruptible: false)
    end

    def target_exists?(path)
      File.exist?(path) || File.symlink?(path)
    end
  end
end
