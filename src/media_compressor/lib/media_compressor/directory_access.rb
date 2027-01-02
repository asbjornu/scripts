# frozen_string_literal: true

require 'fiddle'

module MediaCompressor
  # Provides directory-relative descriptor access without following symlinks.
  module DirectoryAccess
    SYMLINK_ENTRY = Struct.new(:path) do
      def directory?
        false
      end
    end.new(nil).freeze

    module_function

    def open_verified(path, expected)
      dir = Dir.open(path)
      stat = fstat(dir.fileno)
      return dir if directory_matches?(stat, expected)

      dir.close
      nil
    rescue SystemCallError
      dir&.close
      nil
    end

    def fstat(descriptor)
      io = IO.for_fd(descriptor, autoclose: false)
      io.stat
    ensure
      io&.close
    end

    def lstat_child(dir_fd, name)
      fd = openat(dir_fd, name)
      begin
        stat = fstat(fd)
      ensure
        close(fd)
      end
      stat.directory? || stat.file? ? stat : nil
    rescue Errno::ELOOP
      SYMLINK_ENTRY
    rescue SystemCallError
      nil
    end

    def openat(dir_fd, name)
      pointer = Fiddle::Pointer[name]
      fd = openat_function.call(dir_fd, pointer, File::RDONLY | File::NOFOLLOW | File::NONBLOCK, 0)
      return fd if fd >= 0

      raise SystemCallError.new("openat #{name}", Fiddle.last_error)
    end

    def close(descriptor)
      IO.for_fd(descriptor).close
    rescue SystemCallError
      nil
    end

    def directory_matches?(stat, expected)
      stat.directory? && stat.dev == expected.dev && stat.ino == expected.ino
    end

    def openat_function
      @openat_function ||= begin
        libc = Fiddle.dlopen(nil)
        Fiddle::Function.new(
          libc['openat'],
          [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
          Fiddle::TYPE_INT
        )
      end
    end
    private_class_method :openat_function
  end
end
