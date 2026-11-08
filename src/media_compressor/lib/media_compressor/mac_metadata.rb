# frozen_string_literal: true

require_relative 'fiddle_loader'
require_relative 'mac_xattr_reader'

MediaCompressor::FiddleLoader.require_fiddle

module MediaCompressor
  # macOS libc wrappers for extended attributes and file birth time.
  module MacMetadata
    LIBRARY = begin
      Fiddle.dlopen('/usr/lib/libSystem.B.dylib')
    rescue Fiddle::DLError
      nil
    end

    if LIBRARY
      SETXATTR = Fiddle::Function.new(
        LIBRARY['setxattr'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
         Fiddle::TYPE_LONG, Fiddle::TYPE_INT, Fiddle::TYPE_INT],
        Fiddle::TYPE_INT
      )

      SETATTRLIST = Fiddle::Function.new(
        LIBRARY['setattrlist'],
        [Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP, Fiddle::TYPE_VOIDP,
         Fiddle::TYPE_LONG, Fiddle::TYPE_LONG],
        Fiddle::TYPE_INT
      )
    end

    ATTR_BIT_MAP_COUNT = 5
    ATTR_CMN_CRTIME = 0x00000200

    module_function

    def xattrs(path)
      MacXattrReader.xattrs(path)
    end

    def xattr_names(path)
      MacXattrReader.xattr_names(path)
    end

    def xattr_value(path, name)
      MacXattrReader.xattr_value(path, name)
    end

    def set_xattrs(path, attributes)
      return if LIBRARY.nil?

      attributes.each do |name, value|
        pointer = value.empty? ? Fiddle::NULL : Fiddle::Pointer[value]
        result = SETXATTR.call(cstr(path), cstr(name), pointer, value.bytesize, 0, 0)
        raise_system_error("setxattr #{path} (#{name})") unless result.zero?
      end
    end

    def set_birthtime(path, time)
      return false if LIBRARY.nil?

      attrlist = [ATTR_BIT_MAP_COUNT, 0, ATTR_CMN_CRTIME, 0, 0, 0, 0].pack('S S L L L L L')
      attrbuf = [time.to_i, time.nsec].pack('q q')
      result = SETATTRLIST.call(
        cstr(path), Fiddle::Pointer[attrlist], Fiddle::Pointer[attrbuf], attrbuf.bytesize, 0
      )
      raise_system_error("setattrlist #{path}") unless result.zero?

      true
    end

    def cstr(string)
      Fiddle::Pointer["#{string}\0"]
    end

    def raise_system_error(message)
      errno = Fiddle.last_error
      errno = Errno::EIO::Errno if errno.zero?
      raise SystemCallError.new(message, errno)
    end
  end
end
