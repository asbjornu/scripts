# frozen_string_literal: true

require 'timeout'
RSpec.describe MediaCompressor::CommandRunner do
  around do |example|
    Dir.mktmpdir('mc-command-runner') do |dir|
      @dir = dir
      example.run
    end
  end

  def executable(name, body)
    path = File.join(@dir, name)
    write_executable(path, "#!/usr/bin/env bash\n#{body}")
    path
  end

  def wait_for_file(path, timeout: 3)
    deadline = Time.now + timeout
    until File.exist?(path)
      raise "Timed out waiting for #{path}" if Time.now >= deadline

      sleep 0.01
    end
  end

  def stop_worker(thread, tracker)
    tracker&.cancel
    return unless thread
    return unless thread.join(5).nil?

    thread.kill
    raise 'worker did not stop' if thread.join(5).nil?
  end

  def wait_for_pid(path, timeout: 3)
    deadline = Time.now + timeout
    loop do
      begin
        if File.exist?(path)
          value = File.read(path)
          return value.to_i if value.match?(/\A\d+\n\z/) && value.to_i.positive?
        end
      rescue Errno::ENOENT
        nil
      end
      raise "Timed out waiting for PID in #{path}" if Time.now >= deadline

      sleep 0.01
    end
  end

  it 'reports parsed and clamped ffmpeg progress fractions' do
    ffmpeg = executable('ffmpeg', "printf 'out_time_us=2500000\\n'\n" \
                                   "printf 'out_time=00:00:05.000\\n'\n" \
                                   "printf 'out_time_us=99999999\\n'\n")
    updates = []
    progress = lambda do |phase, fraction = nil, detail = nil|
      updates << [phase, fraction, detail]
    end

    described_class.new(log: ->(_) {}).run_ffmpeg([ffmpeg], 10.0, progress, :encoding, 'encoding')

    expect(updates).to eq(
      [
        [:encoding, nil, 'encoding'],
        [:encoding, 0.25, 'encoding'],
        [:encoding, 0.5, 'encoding'],
        [:encoding, 1.0, 'encoding']
      ]
    )
  end

  it 'terminates ffmpeg and propagates progress callback errors' do
    ffmpeg = executable(
      'ffmpeg-progress-error',
      "awk 'BEGIN { for (i=0;i<20000;i++) printf \"out_time_us=1000000\\n\" }'\nsleep 30\n"
    )
    error = RuntimeError.new('progress failed')
    calls = 0
    progress = lambda do |_phase, fraction = nil, _detail = nil|
      next unless fraction

      calls += 1
      raise error
    end

    Timeout.timeout(3) do
      expect do
        described_class.new(log: ->(_) {}).run_ffmpeg(
          [ffmpeg], 10.0, progress, :encoding, 'encoding'
        )
      end.to raise_error(error)
    end
    expect(calls).to eq(1)
  end

  it 'does not hang when a descendant keeps pipes open after the leader exits' do
    spawner = executable('spawner', "sleep 30 &\nexit 0\n")
    runner = MediaCompressor::SubprocessRunner.new

    Timeout.timeout(5) do
      _stdout, _stderr, status = runner.capture3([spawner])
      expect(status.success?).to be(true)
    end
  end

  it 'does not hang CommandRunner#run on descendants holding pipes' do
    spawner = executable('spawner', "sleep 30 &\nexit 0\n")

    Timeout.timeout(5) do
      expect { described_class.new(log: ->(_) {}).run([spawner]) }.not_to raise_error
    end
  end

  it 'does not hang ffmpeg progress reading on descendants holding pipes' do
    ffmpeg = executable('ffmpeg-bg', "printf 'out_time_us=1000000\\n'\nsleep 30 &\nexit 0\n")
    updates = []
    progress = lambda do |_phase, fraction = nil, _detail = nil|
      updates << fraction
    end

    Timeout.timeout(5) do
      described_class.new(log: ->(_) {}).run_ffmpeg([ffmpeg], 10.0, progress, :encoding, 'encoding')
    end
    expect(updates).to include(0.1)
  end

  it 'terminates background descendants after the process leader exits' do
    marker = File.join(@dir, 'child_pid')
    tracker = MediaCompressor::ProcessTracker.new
    runner = MediaCompressor::SubprocessRunner.new(tracker)

    runner.capture3(['/bin/sh', '-c', "sleep 30 & echo $! > #{Shellwords.escape(marker)}"])

    child_pid = wait_for_pid(marker)
    deadline = Time.now + 1.0
    loop do
      begin
        Process.kill(0, child_pid)
      rescue Errno::ESRCH
        break
      end
      raise 'descendant still alive' if Time.now >= deadline

      sleep 0.01
    end
    expect { Process.kill(0, child_pid) }.to raise_error(Errno::ESRCH)
  end

  it 'cleans up when a worker is killed between spawning and registration' do
    marker = File.join(@dir, 'pid')
    tracker = MediaCompressor::ProcessTracker.new
    register_started = Queue.new
    release = Queue.new
    allow(tracker).to receive(:register).and_wrap_original do |method, pid, wait_thr|
      register_started << pid
      release.pop
      method.call(pid, wait_thr)
    end
    thread = Thread.new do
      tracker.process(['/bin/sh', '-c', "echo $$ > #{Shellwords.escape(marker)}; sleep 30"]) { nil }
    end
    begin
      pid = Timeout.timeout(5) { register_started.pop }
      marker_pid = wait_for_pid(marker)
    ensure
      thread.kill
      release << true
      Timeout.timeout(5) { thread.join }
    end

    expect(marker_pid).to eq(pid)
    expect { Process.kill(0, pid) }.to raise_error(Errno::ESRCH)
  end

  it 'terminates and waits for the process group when interrupted' do
    marker = File.join(@dir, 'pid')
    tracker = MediaCompressor::ProcessTracker.new
    started = Queue.new
    thread = Thread.new do
      tracker.process(['/bin/sh', '-c', "echo $$ > #{marker}; sleep 30"]) do |_stdin, _stdout, _stderr, _wait_thr|
        started << true
        sleep 30
      end
    rescue Interrupt
      nil
    end
    pid = nil
    begin
      Timeout.timeout(5) { started.pop }
      pid = wait_for_pid(marker)
    ensure
      pid ? thread.raise(Interrupt) : thread.kill
      stop_worker(thread, tracker)
    end

    expect { Process.kill(0, -pid) }.to raise_error(Errno::ESRCH)
  end

  it 'delivers timeout errors while a subprocess body is running' do
    tracker = MediaCompressor::ProcessTracker.new
    pid = nil
    started = Time.now

    expect do
      Timeout.timeout(0.2) do
        tracker.process(['/bin/sh', '-c', 'sleep 5']) do |_stdin, _stdout, _stderr, wait_thr|
          pid = wait_thr.pid
          sleep 5
        end
      end
    end.to raise_error(Timeout::Error)

    expect(Time.now - started).to be < 2
    expect { Process.kill(0, -pid) }.to raise_error(Errno::ESRCH)
  end

  it 'cancels a running subprocess and raises Interrupt' do
    script = executable('slow', "echo running > #{Shellwords.escape(File.join(@dir, 'started'))}\nsleep 30\n")
    tracker = MediaCompressor::ProcessTracker.new
    runner = MediaCompressor::SubprocessRunner.new(tracker)
    error = nil
    thread = Thread.new do
      runner.capture3([script])
    rescue Interrupt => e
      error = e
    end
    begin
      wait_for_file(File.join(@dir, 'started'))
      tracker.cancel
      expect(thread.join(5)).not_to be_nil
    ensure
      stop_worker(thread, tracker)
    end

    expect(error).to be_a(Interrupt)
  end

  it 'raises CommandError with trimmed stderr when a command fails' do
    ffmpeg = executable('ffmpeg', "echo 'encode  failed' >&2\nexit 2\n")

    expect { described_class.new(log: ->(_) {}).run([ffmpeg]) }
      .to raise_error(MediaCompressor::CommandError, 'ffmpeg failed: encode failed')
  end

  it 'scrubs invalid stderr bytes before formatting errors' do
    ffmpeg = executable('ffmpeg-bad-stderr', "printf '\\377encode failed' >&2\nexit 1\n")
    error = nil

    begin
      described_class.new(log: ->(_) {}).run([ffmpeg])
    rescue MediaCompressor::CommandError => e
      error = e
    end

    expect(error.message.valid_encoding?).to be(true)
    expect(error.message).to include('encode failed')
  end

  it 'rejects disallowed stderr from a successful ffmpeg run' do
    ffmpeg = executable('ffmpeg-warning', "echo 'unexpected warning' >&2\nexit 0\n")

    expect do
      validator = ->(stderr) { !stderr.include?('unexpected') }
      described_class.new(log: ->(_) {}).run_ffmpeg(
        [ffmpeg], 10.0, nil, :encoding, 'encoding', &validator
      )
    end.to raise_error(MediaCompressor::CommandError, /unexpected warning/)
  end
end
