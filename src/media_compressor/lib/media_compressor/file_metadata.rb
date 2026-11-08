# frozen_string_literal: true

module MediaCompressor
  # Captures and restores file system metadata before the source is replaced.
  class FileMetadata
    # macOS manages these access and provenance attributes itself; recovery
    # hard links and system operations can add or update them on an inode.
    VOLATILE_XATTRS = [
      'com.apple.macl',
      'com.apple.provenance',
      'com.apple.lastuseddate#PS',
      'com.dropbox.attrs'
    ].freeze

    attr_reader :signature

    def self.volatile_xattrs(path)
      filtered = MacMetadata.xattrs(path).select { |name, _value| VOLATILE_XATTRS.include?(name.to_s) }
      filtered.sort_by { |name, _value| name.to_s }
    end

    def self.capture(paths, options = nil)
      return {} unless capture_enabled?(options)

      metadata = {}
      paths.each_with_index do |path, index|
        capture_path(metadata, path, options)
        yield(index + 1, paths.length) if block_given?
      end
      metadata
    end

    def self.capture_path(metadata, path, options)
      return unless File.file?(path) && !File.symlink?(path)
      return unless selected_category?(path, options)

      metadata[path] = new(path)
    rescue StandardError
      nil
    end
    private_class_method :capture_path

    def self.capture_enabled?(options)
      !options.respond_to?(:apply) || options.apply
    end

    def self.selected_category?(path, options)
      return true if options.nil?

      category = Formats.category(path)
      !category.nil? && options.only.include?(category)
    end

    def initialize(path)
      @stat = File.stat(path)
      @signature = SourceState.signature_from_stat(@stat)
      @xattrs = MacMetadata.xattrs(path)
      @birthtime = birthtime
      @acl = MacAcl.acl(path)
    end

    def size
      @stat.size
    end

    def matches?(path)
      current = self.class.new(path)
      comparable_metadata == current.comparable_metadata
    rescue StandardError
      false
    end

    def comparable_metadata
      [@stat.uid, @stat.gid, @stat.mode, @stat.mtime,
       @birthtime, sorted_xattrs, @acl]
    end

    def volatile_xattrs_changed?(path)
      volatile_snapshot != self.class.volatile_xattrs(path)
    end

    def volatile_snapshot
      filtered = @xattrs.select { |name, _value| VOLATILE_XATTRS.include?(name.to_s) }
      filtered.sort_by { |name, _value| name.to_s }
    end

    def apply(target)
      File.chown(@stat.uid, @stat.gid, target)
      File.utime(@stat.atime, @stat.mtime, target)
      MacMetadata.set_birthtime(target, @birthtime) if @birthtime
      MacMetadata.set_xattrs(target, @xattrs)
      File.chmod(@stat.mode & 0o7777, target)
      MacAcl.set_acl(target, @acl)
    end

    private

    def sorted_xattrs
      @xattrs.reject { |name, _value| VOLATILE_XATTRS.include?(name.to_s) }
             .sort_by { |name, _value| name.to_s }
    end

    def birthtime
      @stat.birthtime
    rescue NotImplementedError
      nil
    end
  end
end
