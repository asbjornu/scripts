# frozen_string_literal: true

require_relative 'fiddle_loader'

MediaCompressor::FiddleLoader.require_fiddle

module MediaCompressor
  # macOS libc wrappers for file access-control lists.
  module MacAcl
    LIBRARY = begin
      Fiddle.dlopen('/usr/lib/libSystem.B.dylib')
    rescue Fiddle::DLError
      nil
    end

    if LIBRARY
      ACL_GET_FILE = Fiddle::Function.new(
        LIBRARY['acl_get_file'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT],
        Fiddle::TYPE_VOIDP
      )
      ACL_SET_FILE = Fiddle::Function.new(
        LIBRARY['acl_set_file'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
        Fiddle::TYPE_INT
      )
      ACL_TO_TEXT = Fiddle::Function.new(
        LIBRARY['acl_to_text'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP],
        Fiddle::TYPE_VOIDP
      )
      ACL_FROM_TEXT = Fiddle::Function.new(
        LIBRARY['acl_from_text'],
        [Fiddle::TYPE_VOIDP],
        Fiddle::TYPE_VOIDP
      )
      ACL_FREE = Fiddle::Function.new(
        LIBRARY['acl_free'],
        [Fiddle::TYPE_VOIDP],
        Fiddle::TYPE_INT
      )
      ACL_INIT = Fiddle::Function.new(
        LIBRARY['acl_init'],
        [Fiddle::TYPE_INT],
        Fiddle::TYPE_VOIDP
      )
    end

    ACL_TYPE_EXTENDED = 0x00000100

    module_function

    def acl(path)
      return nil if LIBRARY.nil?

      acl_ptr = ACL_GET_FILE.call(cstr(path), ACL_TYPE_EXTENDED)
      return missing_acl(path) if acl_ptr.null?

      begin
        acl_to_string(acl_ptr, path)
      ensure
        ACL_FREE.call(acl_ptr)
      end
    end

    def missing_acl(path)
      errno = Fiddle.last_error
      return nil if errno == Errno::ENOENT::Errno && File.exist?(path)

      raise_system_error("acl_get_file #{path}", errno)
    end

    def acl_to_string(acl_ptr, path)
      length = Fiddle::Pointer.malloc(Fiddle::SIZEOF_LONG, Fiddle::RUBY_FREE)
      length[0, Fiddle::SIZEOF_LONG] = [0].pack('q')
      text_ptr = ACL_TO_TEXT.call(acl_ptr, length)
      raise_system_error("acl_to_text #{path}") if text_ptr.null?

      begin
        text_ptr[0, length[0, Fiddle::SIZEOF_LONG].unpack1('q')]
      ensure
        ACL_FREE.call(text_ptr)
      end
    end

    def set_acl(path, text)
      return true if LIBRARY.nil?
      return clear(path) if text.nil?

      parse_and_set_acl(path, text)
    end

    def clear(path)
      return true if LIBRARY.nil?

      acl_ptr = ACL_INIT.call(0)
      raise_system_error("acl_init #{path}") if acl_ptr.null?

      begin
        result = ACL_SET_FILE.call(cstr(path), ACL_TYPE_EXTENDED, acl_ptr)
        raise_system_error("acl_clear #{path}") unless result.zero?

        true
      ensure
        ACL_FREE.call(acl_ptr)
      end
    end

    def parse_and_set_acl(path, text)
      acl_ptr = ACL_FROM_TEXT.call(cstr(text))
      raise_system_error("acl_from_text #{path}") if acl_ptr.null?

      begin
        result = ACL_SET_FILE.call(cstr(path), ACL_TYPE_EXTENDED, acl_ptr)
        raise_system_error("acl_set_file #{path}") unless result.zero?

        true
      ensure
        ACL_FREE.call(acl_ptr)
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
