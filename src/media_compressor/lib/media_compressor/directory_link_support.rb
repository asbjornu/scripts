# frozen_string_literal: true

module MediaCompressor
  # Verifies hard-link support in a destination directory without leaving probes.
  module DirectoryLinkSupport
    module_function

    def verify(directory)
      directory = File.expand_path(directory)
      raise CommandError, "destination directory not found: #{directory}" unless File.directory?(directory)

      first = Recovery.backup_path(File.join(directory, 'link'), 'probe')
      second = Recovery.backup_path(File.join(directory, 'link'), 'probe')
      created = false
      linked = false
      begin
        File.open(first, File::WRONLY | File::CREAT | File::EXCL, 0o600) {}
        created = true
        File.link(first, second)
        linked = true
      rescue SystemCallError => e
        raise CommandError, "hard links are not supported in #{directory}: #{e.message}"
      ensure
        Recovery.delete(first) if created
        Recovery.delete(second) if linked
      end
    end
  end
end
