# frozen_string_literal: true

require 'shellwords'

module MediaCompressor
  # Raised when an external encoder fails.
  class CommandError < StandardError; end

  # Runs external commands, optionally streaming ffmpeg progress updates.
  class CommandRunner
    def initialize(log: nil, verbose: false, tracker: ProcessTracker.new)
      @log = log || ->(line) { puts line }
      @verbose = verbose
      @tracker = tracker
      @subprocess = SubprocessRunner.new(tracker)
    end

    def run(command)
      log_command(command)
      execute(command)
    end

    def run_ffmpeg(command, duration, progress, phase, detail, &stderr_validator)
      log_command(command)
      return execute(command, stderr_validator: stderr_validator) unless progress

      progress.call(phase, nil, detail)
      stdout_reader = nil
      begin
        open_process(command) do |stdout, stderr, wait_thr|
          stderr_reader = read_thread(stderr)
          progress_options = { duration: duration, callback: progress, phase: phase, detail: detail }
          stdout_reader = FfmpegProgress.new(stdout, @tracker, progress_options)
          status = stdout_reader.wait_for_process(wait_thr)
          @tracker.terminate_group(wait_thr.pid)
          stdout_reader.join
          error = TerminalText.scrub(stderr_reader.value)
          callback_error = stdout_reader.error
          raise callback_error if callback_error

          @tracker.check!
          validate_stderr!(command, error, stderr_validator) if status.success?
          raise failure(command, error) unless status.success?
        end
      ensure
        stdout_reader&.join
      end
    end

    def request_cancel
      @tracker.request_cancel
    end

    def finish_cancel
      @tracker.finish_cancel
    end

    def cancel
      @tracker.cancel
    end

    private

    def execute(command, stderr_validator: nil)
      open_process(command) do |stdout, stderr, wait_thr|
        stdout_reader = read_thread(stdout)
        stderr_reader = read_thread(stderr)
        status = wait_thr.value
        @tracker.terminate_group(wait_thr.pid)
        stdout_reader.value
        error = TerminalText.scrub(stderr_reader.value)
        @tracker.check!
        validate_stderr!(command, error, stderr_validator) if status.success?
        raise failure(command, error) unless status.success?
      end
    end

    def validate_stderr!(command, stderr, validator)
      stderr = TerminalText.scrub(stderr)
      return if validator.nil? || stderr.strip.empty?
      raise failure(command, stderr) unless validator.call(stderr)
    end

    def read_thread(stream)
      Thread.new do
        stream.read
      rescue IOError
        ''
      end
    end

    def open_process(command, &block)
      @subprocess.with_process(command, &block)
    end

    def failure(command, stderr)
      CommandError.new("#{File.basename(command.first)} failed: #{error_message(stderr)}")
    end

    def log_command(command)
      @log.call(command.shelljoin) if @verbose
    end

    def error_message(stderr)
      message = TerminalText.scrub(stderr).strip.gsub(/\s+/, ' ')
      message.empty? ? 'no error output' : message[0, 2000]
    end
  end
end
