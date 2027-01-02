# frozen_string_literal: true

module MediaCompressor
  # A conversion that the converter can perform.
  Plan = Struct.new(
    :source, :target, :category, :kind, :source_size, :note, :in_place,
    :source_signature, :target_signature, :target_plan_signature, :target_fingerprint, :source_fingerprint,
    :source_metadata, :target_metadata, :source_ancestry,
    keyword_init: true
  ) do
    def conversion_reason
      return if note.to_s.empty?

      action = case kind
               when :video_remux then 'remux'
               when :image then 'convert'
               else 'encode'
               end
      "#{action}: #{note}"
    end
  end

  # A file that was deliberately left alone before conversion.
  Skip = Struct.new(:source, :reason, :message, keyword_init: true)

  # Turns a list of paths into conversion plans and skips.
  class Planner
    def initialize(options, probe: nil, metadata: {})
      @options = options
      @probe = probe
      @builder = PlanBuilder.new(options, probe, metadata)
      @precheck = PlanPrecheck.new(options)
      @categories = CategoryPlanner.new(options, probe, @builder)
    end

    def plan(paths, discovered: false, stage: nil, &progress)
      Paths.with_case_sensitivity_cache(probe: @options.apply) do
        discovery = DiscoveredOutputs.new(@options)
        ancestry = paths.respond_to?(:ancestry) ? paths.ancestry : {}
        raw_results = PlanRunner.new(@options).run(paths, progress: progress) do |path|
          plan_path(path, ancestry[path])
        end
        PlanResultResolver.new(@options, discovery).resolve(paths, raw_results, discovered, stage: stage)
      end
    end

    private

    def plan_path(path, ancestry = nil)
      category = Formats.category(path)
      return skip(path, :unsupported, "unsupported format #{File.extname(path)}") unless category
      return skip(path, :source_changed, 'source path changed during planning') unless DirectoryAncestry.valid?(path, ancestry)

      invalid = path_skip(path)
      return invalid if invalid

      rejected = @precheck.reject(path, category)
      return rejected if rejected
      return plan_existing_output(path, category, ancestry) unless File.exist?(path)

      dispatch(path, category, @builder.metadata(path), ancestry)
    rescue UnsupportedMediaError => e
      skip(path, :unsupported, e.message)
    rescue SourceChangedDuringPlanning
      skip(path, :source_changed, 'source changed during planning')
    rescue StandardError => e
      skip(path, :planning_failed, e.message)
    end

    def path_skip(path)
      package = package_skip(path)
      return package if package
      return skip(path, :symlink, 'symbolic link') if File.symlink?(path)
      return skip(path, :not_a_file, 'not a regular file') unless !File.exist?(path) || File.file?(path)

      nil
    end

    def plan_existing_output(path, category, ancestry)
      resolved = ExistingOutput.new(@options, path, category).resolve
      resolved.is_a?(Skip) ? resolved : dispatch(resolved, category, @builder.metadata(resolved), ancestry)
    end

    def package_skip(path)
      return skip(path, :excluded, 'explicitly excluded') if Paths.excluded_path?(path, @options.excluded_paths)
      return skip(path, :photos_library, 'inside an Apple Photos library') if Paths.photos_library?(path, @options.photos_libraries)
      return skip(path, :project_package, 'inside a protected project package') if Paths.project_package?(path)
      return skip(path, :trash_directory, 'inside a Trash directory') if Paths.trash_directory?(path)

      nil
    end

    def dispatch(path, category, metadata, ancestry)
      target = @builder.target(path, category)
      return skip(path, :excluded, 'destination is explicitly excluded') if Paths.excluded_path?(target, @options.excluded_paths)
      return skip(path, :target_exists, Paths.target_message(target)) if Paths.target_blocked?(path, target, @options.reencode)

      case category
      when :video then @categories.plan_video(path, target, metadata, ancestry)
      when :audio then @categories.plan_audio(path, target, metadata, ancestry)
      when :image then @categories.plan_image(path, target, metadata, ancestry)
      end
    end

    def skip(path, reason, message)
      Skip.new(source: path, reason: reason, message: message)
    end
  end
end
