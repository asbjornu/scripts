# frozen_string_literal: true

require 'rbconfig'

module MediaCompressor
  # Detects macOS package directories such as GarageBand and Logic projects.
  module Packages
    KNOWN_EXTENSIONS = %w[
      .action .album .app .appex .aplibrary .band .bundle .component .download
      .fcpbundle .framework .imovieproject .imovielibrary .key .kext .localized
      .logicx .mdimporter .numbers .pages .pane .photoslibrary .playground .plugin
      .prefpane .qlgenerator .rcproject .rtfd .saver .scnassets .scriptSuite
      .service .tvlibrary .workflow .xcassets .xcdatamodeld .xcodeproj
      .xcworkspace
    ].freeze

    @cache = {}
    @cache_mutex = Mutex.new
    @checker_mutex = Mutex.new
    @checker = nil

    module_function

    def inside_package?(path)
      current = File.directory?(path) ? File.expand_path(path) : File.dirname(File.expand_path(path))
      loop do
        return true if package_directory?(current)

        parent = File.dirname(current)
        return false if parent == current

        current = parent
      end
    end

    def package_directory?(path)
      expanded = File.expand_path(path)
      cached = @cache_mutex.synchronize { @cache[expanded] }
      return cached unless cached.nil?

      result = compute_package_directory?(expanded)
      @cache_mutex.synchronize { @cache[expanded] = result }
      result
    end

    def compute_package_directory?(path)
      return false if File.file?(path)

      extension = File.extname(path).downcase
      return true if KNOWN_EXTENSIONS.include?(extension)
      return false unless File.directory?(path) && macos?

      result = macos_package?(path)
      result != false
    end

    def macos?(host_os = RbConfig::CONFIG['host_os'])
      host_os.to_s.match?(/darwin/)
    end

    def macos_package?(path)
      checker.package?(path)
    end

    def checker
      @checker_mutex.synchronize do
        @checker ||= NativePackageChecker.new
        @checker.ensure_ready!
        @checker
      end
    end
  end
end
