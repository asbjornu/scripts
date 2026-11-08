# frozen_string_literal: true

module MediaCompressor
  # Restores a source and cleans up staged files after a failed disposal.
  class SourceRollback
    def initialize(path, state)
      @path = path
      @backup = state[:backup]
      @recovery = state[:recovery]
      @staging = state[:staging]
    end

    def run
      if @staging
        rollback_staging
        Recovery.cleanup_staging(@staging)
        return false if Recovery.exists?(@staging)
      end
      discard_invalid_recovery
      return true unless Recovery.exists?(@backup) || Recovery.exists?(@recovery)

      if Recovery.exists?(@path)
        remove_duplicate
      else
        restore_original
      end
    end

    private

    def rollback_staging
      return false unless Recovery.exists?(@staging)

      if @recovery && Recovery.same_file?(@staging, @recovery)
        Recovery.delete(@staging)
        return false
      end

      Recovery.restore(@path, [@staging])
    end

    def discard_invalid_recovery
      Recovery.delete(@recovery) if @recovery && File.symlink?(@recovery)
    end

    def remove_duplicate
      return false if File.symlink?(@path)

      original = [@backup, @recovery].compact.find { |candidate| Recovery.real_file?(candidate) }
      return false unless original && Recovery.same_file?(@path, original)

      Recovery.delete(@backup)
      Recovery.delete(@recovery)
      true
    end

    def restore_original
      return false unless Recovery.restore(@path, [@backup, @recovery])

      Recovery.delete(@backup)
      Recovery.delete(@recovery)
      true
    end
  end
end
