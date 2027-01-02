# frozen_string_literal: true

require 'digest'
require 'securerandom'

module MediaCompressor
  # Private recovery paths for displaced files.
  module Recovery
    GENERATED_NAME = %r{\A\.mc-(?:\d+-[0-9a-f]+\.(?:src|bak|rec|probe|rollback|swap|stage|tmp)(?:\.[^/]*)?|report-\d+-[0-9a-f]+\.tmp)\z}.freeze

    module_function

    def generated_name?(name)
      GENERATED_NAME.match?(File.basename(name.to_s))
    end

    def backup_path(path, kind)
      loop do
        candidate = File.join(
          File.dirname(path),
          ".mc-#{Process.pid}-#{SecureRandom.hex(8)}.#{kind}#{File.extname(path)}"
        )
        return candidate unless exists?(candidate)
      end
    end

    def link(path, kind)
      recovery = backup_path(path, kind)
      File.link(path, recovery)
      recovery
    end

    def verify_link_support(path)
      probe = backup_path(path, 'probe')
      created = false
      begin
        File.link(path, probe)
        created = true
      rescue Errno::ENOENT
        raise
      rescue SystemCallError => e
        raise CommandError, "could not create recovery hard link for #{path}: #{e.message}"
      ensure
        delete(probe) if created
      end
    end

    def staging_path(path)
      loop do
        directory = File.join(File.dirname(path), ".mc-#{Process.pid}-#{SecureRandom.hex(8)}.stage")
        next if exists?(directory)

        Dir.mkdir(directory, 0o700)
        prepare_private_directory(directory)
        return File.join(directory, File.basename(path))
      end
    end

    def cleanup_staging(staging)
      return unless staging

      directory = File.dirname(staging)
      Dir.rmdir(directory) if File.directory?(directory) && Dir.empty?(directory)
    rescue SystemCallError
      nil
    end

    def prepare_private_directory(path)
      MacAcl.clear(path)
      stat = File.lstat(path)
      return if stat.directory? && (stat.mode & 0o777) == 0o700 && MacAcl.acl(path).nil?

      raise CommandError, "temporary directory is not private: #{path}"
    end

    def verify_directory_link_support(directory)
      DirectoryLinkSupport.verify(directory)
    end

    def fingerprint(path, preserve_atime: false)
      Fingerprint.digest(path, preserve_atime: preserve_atime)
    end

    def fingerprint_details(path, preserve_atime: false)
      Fingerprint.details(path, preserve_atime: preserve_atime)
    end

    def delete(path)
      File.delete(path) if path && exists?(path)
    end

    def restore(target, candidates)
      return false if exists?(target)

      source = candidates.compact.find { |candidate| real_file?(candidate) }
      return false unless source

      begin
        File.link(source, target)
      rescue Errno::EEXIST
        return false
      end
      return false unless same_file?(source, target)

      File.delete(source)
      true
    end

    def real_file?(path)
      return false if path.nil?

      File.lstat(path).file?
    rescue SystemCallError
      false
    end

    def same_file?(left, right)
      left_stat = File.lstat(left)
      right_stat = File.lstat(right)
      left_stat.file? && right_stat.file? &&
        left_stat.dev == right_stat.dev && left_stat.ino == right_stat.ino
    rescue SystemCallError
      false
    end

    def exists?(path)
      !path.nil? && (File.exist?(path) || File.symlink?(path))
    end
  end
end
