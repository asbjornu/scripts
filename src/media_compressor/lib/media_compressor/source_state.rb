# frozen_string_literal: true

module MediaCompressor
  # Captures source identity and modification state before encoding.
  class SourceState
    attr_reader :signature

    def self.signature(path)
      new(path).signature
    rescue SystemCallError
      nil
    end

    def self.signature_from_stat(stat)
      [stat.dev, stat.ino, stat.size, stat.mtime, stat.ctime, stat.mode]
    end

    def self.same_content_signature?(left, right)
      left && right && left.values_at(0, 1, 2, 3, 5) == right.values_at(0, 1, 2, 3, 5)
    end

    def self.target_signatures(path)
      stat = File.lstat(path)
      [
        [stat.dev, stat.ino, stat.size, stat.mtime, stat.mode],
        signature_from_stat(stat)
      ]
    rescue SystemCallError
      [nil, nil]
    end

    def self.target_signature(path)
      target_signatures(path).first
    end

    def self.target_plan_signature(path)
      target_signatures(path).last
    end

    def initialize(path)
      @signature = self.class.signature_from_stat(File.stat(path))
    end

    def matches?(path)
      self.class.new(path).signature == @signature
    rescue SystemCallError
      false
    end
  end
end
