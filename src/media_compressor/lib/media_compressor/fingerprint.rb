# frozen_string_literal: true

require_relative 'access_time'
require_relative 'stable_digest'

module MediaCompressor
  # Computes content fingerprints while preserving access times safely.
  module Fingerprint
    FUTIMENS = AccessTime::FUTIMENS

    module_function

    def digest(path, preserve_atime: false, interruptible: true)
      with_interrupt_policy(interruptible) do
        digest, _signature, stable = details_unprotected(path, preserve_atime: preserve_atime)
        stable ? digest : nil
      end
    end

    def matches?(path, expected, preserve_atime: false, interruptible: true)
      return false if expected.to_s.empty?

      actual = digest(path, preserve_atime: preserve_atime, interruptible: interruptible)
      !actual.nil? && actual == expected
    end

    def details(path, preserve_atime: false, interruptible: true)
      with_interrupt_policy(interruptible) { details_unprotected(path, preserve_atime: preserve_atime) }
    end

    def details_unprotected(path, preserve_atime: false)
      return details_with_path(path) unless preserve_atime

      details_preserving_atime(path)
    end

    def details_with_path(path)
      File.open(path, 'rb') do |file|
        volatile = FileMetadata.volatile_xattrs(path)
        before = file.stat
        digest, after, stable = StableDigest.read(file, path, before, volatile)
        [digest, SourceState.signature_from_stat(after), stable]
      end
    end

    def details_preserving_atime(path)
      File.open(path, 'rb') do |file|
        volatile = FileMetadata.volatile_xattrs(path)
        before = file.stat
        restored = false
        restore_attempted = false
        begin
          digest, _after, stable = StableDigest.read(file, path, before, volatile)
          if stable
            restore_attempted = true
            AccessTime.restore(file, before)
            restored = true
          end
          [digest, SourceState.signature_from_stat(file.stat), stable]
        rescue SystemCallError
          restored = true if restore_attempted
          raise
        ensure
          restore_interrupted_atime(file, path, before) unless restored
        end
      end
    end

    def restore_interrupted_atime(file, path, before)
      Thread.handle_interrupt(Object => :never) do
        current = file.stat
        stable = same_content_stat?(before, current) && same_path_identity?(path, current)
        AccessTime.restore(file, before) if stable
      end
    end

    def with_interrupt_policy(interruptible, &block)
      if interruptible
        Thread.handle_interrupt(Interrupt => :immediate, &block)
      else
        Thread.handle_interrupt(Object => :never, &block)
      end
    end

    def same_content_stat?(before, after)
      [before.dev, before.ino, before.size, before.mtime, before.ctime, before.mode] ==
        [after.dev, after.ino, after.size, after.mtime, after.ctime, after.mode]
    end

    def same_path_identity?(path, stat)
      current = File.stat(path)
      current.dev == stat.dev && current.ino == stat.ino
    rescue SystemCallError
      false
    end
  end
end
