# frozen_string_literal: true

require 'digest'

module MediaCompressor
  # Reads content digests while tolerating filesystem-owned xattr updates.
  module StableDigest
    MAX_VOLATILE_RETRIES = 2

    module_function

    def read(file, path, before, volatile = nil)
      baseline = before
      volatile ||= FileMetadata.volatile_xattrs(path)
      expected_digest = nil
      attempts = 0
      loop do
        file.rewind
        digest = digest_file(file)
        after = file.stat
        return [digest, after, false] if digest_changed?(expected_digest, digest)
        return [digest, after, stable_relative_to_original?(before, after, attempts)] if
          same_content_stat?(baseline, after) && same_path_identity?(path, after)

        return [digest, after, false] unless retryable_change?(baseline, after, path, volatile)
        return [digest, after, false] if attempts >= MAX_VOLATILE_RETRIES

        expected_digest = digest
        baseline = after
        volatile = FileMetadata.volatile_xattrs(path)
        attempts += 1
      end
    end

    def digest_changed?(expected, digest)
      expected && expected != digest
    end

    def retryable_change?(baseline, after, path, volatile)
      same_content_except_ctime?(baseline, after) &&
        same_path_identity?(path, after) &&
        volatile != FileMetadata.volatile_xattrs(path)
    end

    def stable_relative_to_original?(before, after, attempts)
      attempts.zero? || same_content_except_ctime?(before, after)
    end

    def digest_file(file)
      digest = Digest::SHA256.new
      buffer = +''
      digest.update(buffer) while file.read(65_536, buffer)
      digest.hexdigest
    end

    def same_content_stat?(before, after)
      [before.dev, before.ino, before.size, before.mtime, before.ctime, before.mode] ==
        [after.dev, after.ino, after.size, after.mtime, after.ctime, after.mode]
    end

    def same_content_except_ctime?(before, after)
      before.dev == after.dev && before.ino == after.ino && before.size == after.size &&
        before.mtime == after.mtime && before.mode == after.mode
    end

    def same_path_identity?(path, stat)
      current = File.stat(path)
      current.dev == stat.dev && current.ino == stat.ino
    rescue SystemCallError
      false
    end
  end
end
