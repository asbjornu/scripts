# frozen_string_literal: true

require 'rbconfig'
require_relative 'fiddle_loader'

MediaCompressor::FiddleLoader.require_fiddle

module MediaCompressor
  # Restores file access times through the descriptor-bound futimens call.
  module AccessTime
    LIBRARY = begin
      Fiddle.dlopen('/usr/lib/libSystem.B.dylib')
    rescue Fiddle::DLError
      Fiddle.dlopen(nil)
    end

    FUTIMENS = if LIBRARY
                 begin
                   Fiddle::Function.new(
                     LIBRARY['futimens'],
                     [Fiddle::TYPE_INT, Fiddle::TYPE_VOIDP],
                     Fiddle::TYPE_INT
                   )
                 rescue Fiddle::DLError
                   nil
                 end
               end

    UTIME_OMIT = RbConfig::CONFIG['host_os'].match?(/darwin/) ? -2 : (1 << 30) - 2

    module_function

    def restore(file, stat)
      return true unless FUTIMENS

      times = [stat.atime.to_i, stat.atime.nsec, 0, UTIME_OMIT].pack('q4')
      result = FUTIMENS.call(file.fileno, Fiddle::Pointer[times])
      return true if result.zero?

      errno = Fiddle.last_error
      errno = Errno::EIO::Errno if errno.zero?
      raise SystemCallError.new("futimens #{file.path}", errno)
    end
  end
end
