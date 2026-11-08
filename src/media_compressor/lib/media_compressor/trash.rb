# frozen_string_literal: true

module MediaCompressor
  # Moves validated private staging entries to the macOS Trash.
  # Originals must be restored manually to their original folder and name.
  class Trash
    FALLBACK = '/usr/bin/trash'

    def self.command
      Tools.find('trash') || (FALLBACK if File.executable?(FALLBACK) && !File.directory?(FALLBACK))
    end

    def self.available?
      !command.nil?
    end

    def self.require!
      return if available?

      raise MissingToolError, 'Missing required command: trash'
    end

    def initialize(tracker: ProcessTracker.new)
      @subprocess = SubprocessRunner.new(tracker)
    end

    def move(path)
      command = self.class.command || FALLBACK
      _stdout, stderr, status = @subprocess.capture3([command, path])
      return if status.success?

      message = TerminalText.scrub(stderr).strip
      message = "exit #{status.exitstatus}" if message.empty?
      raise CommandError, "could not move to Trash: #{message}"
    rescue SystemCallError => e
      raise CommandError, "could not move to Trash: #{e.message}"
    end
  end
end
