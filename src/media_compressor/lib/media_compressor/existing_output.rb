# frozen_string_literal: true

module MediaCompressor
  # Resolves a missing original path to an existing converted output.
  class ExistingOutput
    def initialize(options, path, category)
      @options = options
      @path = path
      @category = category
    end

    def resolve
      target = Paths.output_target(@path, @category)
      excluded = exclusion_skip(target)
      return excluded if excluded
      return skip(:project_package, 'inside a protected project package') if Paths.project_package?(@path)
      return skip(:trash_directory, 'inside a Trash directory') if Paths.trash_directory?(@path)
      return skip(:missing, 'file does not exist') unless present?(target)
      return skip(:photos_library, 'inside an Apple Photos library') if Paths.photos_library?(target, @options.photos_libraries)
      return skip(:target_exists, Paths.target_message(target)) if Paths.target_blocked?(@path, target, @options.reencode)

      target
    end

    private

    def exclusion_skip(target)
      return skip(:excluded, 'explicitly excluded') if Paths.excluded_path?(@path, @options.excluded_paths)

      skip(:excluded, 'destination is explicitly excluded') if Paths.excluded_path?(target, @options.excluded_paths)
    end

    def present?(target)
      File.exist?(target) || File.symlink?(target)
    end

    def skip(reason, message)
      Skip.new(source: @path, reason: reason, message: message)
    end
  end
end
