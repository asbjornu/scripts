# frozen_string_literal: true

require_relative 'case_sensitivity'

module MediaCompressor
  # Filesystem-aware path identity helpers.
  module PathIdentity
    include CaseSensitivity

    def resolved_path(path, seen = {})
      expanded = File.expand_path(path)
      return File.realpath(expanded) if File.exist?(expanded)
      return resolve_symlink(expanded, seen) if File.symlink?(expanded)

      parent = File.dirname(expanded)
      return expanded if parent == expanded

      File.join(resolved_path(parent, seen), File.basename(expanded))
    rescue SystemCallError
      expanded || File.expand_path(path)
    end

    def resolve_symlink(path, seen)
      return path if seen[path]

      seen[path] = true
      target = File.readlink(path)
      resolved_path(File.expand_path(target, File.dirname(path)), seen)
    end

    def identity(path)
      stat = File.stat(path)
      "inode:#{stat.dev}:#{stat.ino}"
    rescue SystemCallError
      missing_identity(path)
    end

    def missing_identity(path)
      resolved = resolved_path(path)
      return resolved if File.exist?(resolved)

      entry_identity(resolved)
    end

    def entry_identity(path)
      resolved = resolved_path(path)
      parent = File.dirname(resolved)
      basename = normalized_name(File.basename(resolved), case_insensitive_directory?(parent))
      File.join(parent, basename)
    rescue SystemCallError
      resolved || File.expand_path(path)
    end

    def normalized_name(name, fold_case)
      normalized = name.unicode_normalize(:nfd)
      fold_case ? normalized.downcase : normalized
    rescue Encoding::CompatibilityError, ArgumentError
      fold_case ? name.downcase : name
    end

    def same_file?(left, right)
      return true if identity(left) == identity(right)

      File.identical?(left, right)
    rescue SystemCallError
      false
    end

    def trash_directory?(path)
      [File.expand_path(path), resolved_path(path)].uniq.any? { |candidate| trash_components?(candidate) }
    end

    def trash_components?(path)
      path.split(File::SEPARATOR).any? { |component| %w[.trash .trashes].include?(component.downcase) }
    end

    def excluded_path?(path, excluded_paths)
      return false if excluded_paths.nil? || excluded_paths.empty?

      with_case_sensitivity_cache(probe: false) do
        candidates = exclusion_candidates(path)
        excluded_paths.any? do |excluded|
          roots = exclusion_candidates(excluded)
          candidates.any? { |candidate| roots.any? { |root| within_root?(candidate, root) } }
        end
      end
    end

    def exclusion_candidates(path)
      [File.expand_path(path), resolved_path(path)].uniq.map { |candidate| normalized_comparison_path(candidate) }.uniq
    end

    def normalized_comparison_path(path)
      expanded = File.expand_path(path)
      existing, tail = existing_ancestor(expanded)
      base = File.exist?(existing) ? File.realpath(existing) : existing
      return base if tail.empty?

      fold = case_insensitive_directory?(base_directory(base))
      File.join(base, *tail.map { |name| normalized_name(name, fold) })
    rescue SystemCallError
      expanded
    end

    def existing_ancestor(path)
      existing = path
      tail = []
      until File.exist?(existing)
        parent = File.dirname(existing)
        break if parent == existing

        tail.unshift(File.basename(existing))
        existing = parent
      end
      [existing, tail]
    end

    def base_directory(base)
      File.directory?(base) ? base : File.dirname(base)
    end

    def within_root?(path, root)
      path == root || path.start_with?(root.end_with?(File::SEPARATOR) ? root : "#{root}#{File::SEPARATOR}")
    end
  end
end
