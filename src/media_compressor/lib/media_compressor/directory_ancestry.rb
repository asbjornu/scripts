# frozen_string_literal: true

module MediaCompressor
  # Records verified directory identities from the scan root to a file's parent.
  class DirectoryAncestry
    attr_reader :directory

    def self.valid?(path, ancestry)
      ancestry.nil? || ancestry.valid_for?(path)
    end

    def initialize(path, directories)
      @directory = File.dirname(path)
      @directories = directories.map { |directory, dev, ino| [directory, dev, ino].freeze }.freeze
    end

    def valid_for?(path)
      return false unless File.dirname(path) == @directory

      root, *descendants = @directories
      root ? verify_directory(root, descendants) : false
    end

    private

    def verify_directory(root, descendants)
      held = []
      dir = Dir.open(root[0])
      return false unless matches?(DirectoryAccess.fstat(dir.fileno), root)

      !verify_descendants(dir.fileno, descendants, held).nil?
    rescue SystemCallError
      false
    ensure
      held&.each { |descriptor| DirectoryAccess.close(descriptor) }
      begin
        dir&.close
      rescue StandardError
        nil
      end
    end

    def verify_descendants(current_fd, descendants, held)
      descendants.each do |entry|
        fd = DirectoryAccess.openat(current_fd, File.basename(entry[0]))
        held << fd
        return nil unless matches?(DirectoryAccess.fstat(fd), entry)

        current_fd = fd
      end
      current_fd
    end

    def matches?(stat, entry)
      stat.directory? && stat.dev == entry[1] && stat.ino == entry[2]
    end
  end
end
