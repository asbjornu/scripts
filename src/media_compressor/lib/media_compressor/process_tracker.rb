# frozen_string_literal: true

require 'open3'

module MediaCompressor
  # Tracks child process groups so they can be cancelled on interrupt.
  class ProcessTracker
    def initialize
      @mutex = Mutex.new
      @active = {}
      @cancelled_pids = {}
      @cancelled = false
    end

    def process(command)
      Thread.handle_interrupt(Object => :never) do
        Open3.popen3(*command, pgroup: true) do |stdin, stdout, stderr, wait_thr|
          pid = wait_thr.pid
          begin
            register(pid, wait_thr)
            Thread.handle_interrupt(Object => :immediate) do
              yield(stdin, stdout, stderr, wait_thr)
            end
          ensure
            terminate_group(pid, wait_thr)
            unregister(pid)
          end
        end
      end
    end

    def register(pid, wait_thr = nil)
      cancelled = @mutex.synchronize do
        @active[pid] = wait_thr
        @cancelled_pids[pid] = wait_thr if @cancelled
        @cancelled
      end
      return unless cancelled

      signal('TERM', pid)
      signal('KILL', pid)
    end

    def unregister(pid)
      @mutex.synchronize { @active.delete(pid) }
    end

    def request_cancel
      pids = @mutex.synchronize do
        @cancelled = true
        @active.each { |pid, wait_thr| @cancelled_pids[pid] = wait_thr }
        @cancelled_pids.keys
      end
      pids.each { |pid| signal('TERM', pid) }
    end

    def finish_cancel
      entries = @mutex.synchronize { @cancelled_pids.dup }
      return if entries.empty?

      sleep 0.2
      entries.each do |pid, wait_thr|
        signal('KILL', pid)
        wait_thr&.join(1.0)
        wait_for_group_exit(pid, Time.now + 1.0)
      end
      @mutex.synchronize do
        entries.each_key { |pid| @cancelled_pids.delete(pid) }
      end
    end

    def cancel
      request_cancel
      finish_cancel
    end

    def check!
      raise Interrupt if @mutex.synchronize { @cancelled }
    end

    def terminate_group(pid, wait_thr = nil)
      return unless wait_thr&.alive? || group_alive?(pid)

      signal('TERM', pid)
      deadline = Time.now + 0.2
      wait_thr.join([deadline - Time.now, 0].max) if wait_thr&.alive?
      wait_for_group_exit(pid, deadline)
      signal('KILL', pid)
      wait_thr.join if wait_thr&.alive?
      wait_for_group_exit(pid, Time.now + 1.0)
    end

    private

    def wait_for_group_exit(pid, deadline)
      loop do
        return unless group_alive?(pid)
        break if Time.now >= deadline

        sleep 0.01
      end
    end

    def group_alive?(pid)
      Process.kill(0, -pid)
      true
    rescue Errno::ESRCH, Errno::EPERM
      false
    end

    def signal(name, pid)
      Process.kill(name, -pid)
    rescue SystemCallError
      nil
    end
  end
end
