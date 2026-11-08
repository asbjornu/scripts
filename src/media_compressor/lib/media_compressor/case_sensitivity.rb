# frozen_string_literal: true

module MediaCompressor
  # Detects directory case sensitivity without depending on parent entries.
  module CaseSensitivity
    def with_case_sensitivity_cache(probe: true)
      previous_cache = Thread.current[:media_compressor_case_cache]
      previous_probe = Thread.current[:media_compressor_case_probe]
      if previous_cache.nil?
        Thread.current[:media_compressor_case_cache] = {}
        Thread.current[:media_compressor_case_probe] = probe
      end
      yield
    ensure
      Thread.current[:media_compressor_case_cache] = previous_cache
      Thread.current[:media_compressor_case_probe] = previous_probe
    end

    def case_insensitive_directory?(directory)
      path = existing_directory(directory)
      cache = Thread.current[:media_compressor_case_cache]
      return cache[path] if cache&.key?(path)

      result = probe_enabled? ? probe_case_insensitivity(path) : nil
      result = entries_case_insensitivity(path) if result.nil?
      result = true if result.nil?
      cache[path] = result if cache
      result
    end

    def probe_enabled?
      Thread.current[:media_compressor_case_probe] != false
    end

    def existing_directory(directory)
      path = File.expand_path(directory)
      loop do
        return path if File.directory?(path)

        parent = File.dirname(path)
        return path if parent == path

        path = parent
      end
    end

    def probe_case_insensitivity(directory)
      name = ".mc-case-#{Process.pid}-#{rand(1_000_000)}"
      probe = File.join(directory, name)
      alternate = File.join(directory, name.upcase)
      created = false
      begin
        File.open(probe, File::WRONLY | File::CREAT | File::EXCL, 0o600) {}
        created = true
        File.identical?(probe, alternate)
      rescue SystemCallError
        created ? false : nil
      ensure
        File.delete(probe) if created && exists?(probe)
      end
    end

    def entries_case_insensitivity(directory)
      names = Dir.children(directory)
      names.each do |name|
        result = entry_case_insensitivity(directory, names, name)
        return result unless result.nil?
      end
      nil
    rescue SystemCallError
      nil
    end

    def entry_case_insensitivity(directory, names, name)
      toggled = name.swapcase
      return nil if toggled == name

      original = File.join(directory, name)
      return nil if File.symlink?(original)
      return false if names.include?(toggled)

      alternate = File.join(directory, toggled)
      File.exist?(alternate) && File.identical?(original, alternate)
    rescue SystemCallError
      false
    end

    def exists?(path)
      File.exist?(path) || File.symlink?(path)
    end
  end
end
