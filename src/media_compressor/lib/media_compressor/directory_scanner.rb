# frozen_string_literal: true

module MediaCompressor
  # Recursively enumerates every file inside a directory.
  class DirectoryScanner
    WalkContext = Struct.new(:files, :photos_libraries, :excluded_paths, :progress, :stats, :ancestry)

    # Scanned file paths together with their verified directory ancestry.
    class Result < Array
      attr_reader :ancestry

      def initialize(files, ancestry)
        super(files)
        @ancestry = ancestry
      end
    end

    class << self
      def scan(path, photos_libraries: [], excluded_paths: [], &progress)
        root = File.expand_path(path)
        raise ArgumentError, "Directory is a symbolic link: #{root}" if File.symlink?(root)

        root_stat = lstat_entry(root)
        raise ArgumentError, "Directory not found: #{root}" unless root_stat&.directory?

        context = WalkContext.new([], photos_libraries, excluded_paths, progress, { files: 0, directories: 0 }, {})
        walk(root, context, root_stat, [[root, root_stat.dev, root_stat.ino]])
        Result.new(context.files.sort, context.ancestry)
      end

      private

      def walk(directory, context, expected_stat, ancestry)
        context.stats[:directories] += 1
        notify(context)
        return if ignored_directory?(directory, context)

        dir = DirectoryAccess.open_verified(directory, expected_stat)
        return unless dir

        begin
          child_entries(dir).each do |name|
            next if Recovery.generated_name?(name)

            path = File.join(directory, name)
            stat = DirectoryAccess.lstat_child(dir.fileno, name)
            visit(path, stat, context, ancestry) if stat
          end
        ensure
          begin
            dir.close
          rescue StandardError
            nil
          end
        end
      end

      def visit(path, stat, context, ancestry)
        if stat.directory?
          walk(path, context, stat, ancestry + [[path, stat.dev, stat.ino]])
          return
        end
        return if ignored_entry?(path, context)

        context.files << path
        context.ancestry[path] = DirectoryAncestry.new(path, ancestry)
        context.stats[:files] += 1
        notify(context)
      end

      def ignored_directory?(directory, context)
        Paths.protected_package?(directory, context.photos_libraries) ||
          Paths.excluded_path?(directory, context.excluded_paths)
      end

      def ignored_entry?(path, context)
        Paths.photos_library?(path, context.photos_libraries) ||
          Paths.excluded_path?(path, context.excluded_paths)
      end

      def lstat_entry(path)
        File.lstat(path)
      rescue Errno::EACCES, Errno::EPERM, Errno::ENOENT, Errno::ENOTDIR
        nil
      end

      def notify(context)
        context.progress&.call(context.stats[:files], context.stats[:directories])
      end

      def child_entries(dir)
        dir.children.sort
      rescue Errno::EACCES, Errno::EPERM, Errno::ENOENT, Errno::ENOTDIR
        []
      end
    end
  end
end
