# frozen_string_literal: true

require_relative 'fiddle_loader'

MediaCompressor::FiddleLoader.require_fiddle

module MediaCompressor
  # Reads macOS extended attributes while tolerating concurrent resizes/removals.
  module MacXattrReader
    LIBRARY = begin
      Fiddle.dlopen('/usr/lib/libSystem.B.dylib')
    rescue Fiddle::DLError
      nil
    end

    if LIBRARY
      LISTXATTR = Fiddle::Function.new(
        LIBRARY['listxattr'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_LONG, Fiddle::TYPE_INT],
        Fiddle::TYPE_LONG
      )
      GETXATTR = Fiddle::Function.new(
        LIBRARY['getxattr'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
         Fiddle::TYPE_LONG, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
        Fiddle::TYPE_LONG
      )
    end

    module_function

    def xattrs(path)
      return [] if LIBRARY.nil?

      xattr_names(path).map do |name|
        value = xattr_value(path, name)
        [name, value] unless value.nil?
      rescue SystemCallError => e
        raise unless missing_xattr_error?(e)

        nil
      end.compact
    end

    def missing_xattr_error?(error)
      [93, 61].include?(error.errno)
    end

    def xattr_names(path)
      return [] if LIBRARY.nil?

      with_erange_retry("listxattr #{path}") { list_xattr_names(path) }
    end

    def list_xattr_names(path)
      needed = LISTXATTR.call(cstr(path), Fiddle::NULL, 0, 0)
      raise_system_error("listxattr #{path}") if needed.negative?
      return [] if needed.zero?

      buffer = Fiddle::Pointer.malloc(needed, Fiddle::RUBY_FREE)
      got = LISTXATTR.call(cstr(path), buffer, needed, 0)
      raise_system_error("listxattr #{path}") if got.negative?
      return [] if got.zero?

      buffer[0, got].split("\0").reject(&:empty?)
    end

    def xattr_value(path, name)
      return nil if LIBRARY.nil?

      with_erange_retry("getxattr #{path} (#{name})") { read_xattr_value(path, name) }
    end

    def read_xattr_value(path, name)
      needed = GETXATTR.call(cstr(path), cstr(name), Fiddle::NULL, 0, 0, 0)
      raise_system_error("getxattr #{path} (#{name})") if needed.negative?
      return ''.b if needed.zero?

      buffer = Fiddle::Pointer.malloc(needed, Fiddle::RUBY_FREE)
      got = GETXATTR.call(cstr(path), cstr(name), buffer, needed, 0, 0)
      raise_system_error("getxattr #{path} (#{name})") if got.negative?
      got.zero? ? ''.b : buffer[0, got]
    end

    def with_erange_retry(message)
      attempts = 0
      begin
        yield
      rescue Errno::ERANGE
        attempts += 1
        raise_system_error(message, Errno::ERANGE::Errno) if attempts >= 3
        retry
      end
    end

    def cstr(string)
      Fiddle::Pointer["#{string}\0"]
    end

    def raise_system_error(message, error = Fiddle.last_error)
      error = Errno::EIO::Errno if error.zero?
      raise SystemCallError.new(message, error)
    end
  end
end
