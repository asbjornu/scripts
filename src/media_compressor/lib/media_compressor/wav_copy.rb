# frozen_string_literal: true

require 'tmpdir'

module MediaCompressor
  # Writes and removes private temporary repaired WAV copies.
  module WavCopy
    module_function

    def create(path, header, length)
      directory = Dir.mktmpdir("mc-wav-#{Process.pid}-", Dir.tmpdir)
      temp = File.join(directory, 'source.wav')
      completed = false
      begin
        Recovery.prepare_private_directory(directory)
        write_copy(path, temp, header, length)
        completed = true
        temp
      ensure
        remove(temp) unless completed
      end
    end

    def remove(path)
      return unless path

      directory = File.dirname(path)
      Thread.handle_interrupt(Object => :never) do
        File.delete(path) if File.exist?(path)
        Dir.rmdir(directory) if File.directory?(directory) && Dir.empty?(directory)
      end
    rescue SystemCallError
      nil
    end

    def write_copy(path, temp, header, length)
      File.open(temp, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |output|
        output.binmode
        output.write(header.byteslice(0, 4))
        output.write([length - 8].pack('V'))
        output.write(header.byteslice(8, 4))
        File.open(path, 'rb') do |input|
          input.binmode
          IO.copy_stream(input, output, length - 12, 12)
        end
      end
    end

    private_class_method :write_copy
  end
end
