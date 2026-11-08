# frozen_string_literal: true

module MediaCompressor
  # Path calculations and guards that keep the converter away from protected
  # or ambiguous destinations.
  module Paths
    extend PathIdentity
    extend TiffInspector

    module_function

    def photos_library?(path, extra_libraries)
      candidates = [File.expand_path(path), resolved_path(path)].uniq
      return true if candidates.any? { |candidate| photos_library_components?(candidate) }

      extra_libraries.any? do |library|
        roots = [File.expand_path(library), resolved_path(library)].uniq
        candidates.any? { |candidate| roots.any? { |root| within?(candidate, root) } }
      end
    end

    def photos_library_components?(path)
      path.split(File::SEPARATOR).any? { |component| component.downcase.end_with?('.photoslibrary') }
    end

    def project_package?(path)
      candidates = [File.expand_path(path), resolved_path(path)].uniq
      candidates.any? { |candidate| Packages.inside_package?(candidate) }
    end

    def protected_package?(path, extra_libraries = [])
      photos_library?(path, extra_libraries) || project_package?(path) || trash_directory?(path)
    end

    def within?(path, root)
      return true if path == root

      prefix = root.end_with?(File::SEPARATOR) ? root : "#{root}#{File::SEPARATOR}"
      path.start_with?(prefix)
    end

    def output_target(path, category)
      case category
      when :video then video_target(path)
      when :audio then audio_target(path)
      when :image then image_target(path)
      end
    end

    def video_target(path)
      return path if File.extname(path).downcase == '.mp4'

      "#{strip_extension(path)}.mp4"
    end

    def audio_target(path)
      "#{strip_extension(path)}.flac"
    end

    def image_target(path)
      "#{strip_extension(path)}.heic"
    end

    def source_extension_target(path, category, target = nil)
      target ||= output_target(path, category)
      "#{strip_extension(target)}#{File.extname(path)}#{File.extname(target)}"
    end

    def compressed_target(path)
      "#{strip_extension(path)}.compressed#{File.extname(path)}"
    end

    def in_place?(source, target)
      return true if source == target
      return false unless File.exist?(target)

      File.identical?(source, target) &&
        File.basename(source).downcase == File.basename(target).downcase
    end

    def target_blocked?(source, target, reencode)
      return false if in_place?(source, target)

      exists = File.exist?(target) || File.symlink?(target)
      return false unless exists
      return false if replaceable_target?(target) && File.file?(source)
      return true unless reencode

      !replaceable_target?(target)
    end

    def replaceable_target?(target)
      File.file?(target) && !File.symlink?(target)
    end

    def target_message(target)
      if replaceable_target?(target)
        "converted file already exists: #{File.basename(target)} (use --reencode to re-encode)"
      else
        "target already exists and cannot be replaced: #{File.basename(target)}"
      end
    end

    def strip_extension(path)
      path.sub(%r{\.[^./]+\z}, '')
    end

    def display_path(path)
      home = Dir.home
      return path unless path.start_with?("#{home}#{File::SEPARATOR}")

      "~#{path[home.length..]}"
    end

    # Detects animated PNGs by looking for the acTL chunk before IDAT.
    def animated_png?(path)
      File.open(path, 'rb') do |file|
        return false unless file.read(8) == "\x89PNG\r\n\x1a\n".b

        loop do
          length = file.read(4)
          return false if length.nil? || length.bytesize < 4

          chunk_length = length.unpack1('N')
          chunk_type = file.read(4)
          return true if chunk_type == 'acTL'
          return false if chunk_type == 'IDAT'

          file.seek(chunk_length + 4, IO::SEEK_CUR)
        end
      end
    rescue SystemCallError
      false
    end
  end
end
