# frozen_string_literal: true

RSpec.describe MediaCompressor::WorkerStopper do
  it 'waits for protected cleanup after killing a worker' do
    started = Queue.new
    events = Queue.new
    thread = Thread.new do
      started << true
      sleep 30
    ensure
      Thread.handle_interrupt(Object => :never) do
        sleep 0.05
        events << :cleanup_finished
      end
    end
    started.pop
    allow(described_class).to receive(:join_until)

    described_class.finish([thread])

    expect(events.pop).to eq(:cleanup_finished)
    expect(thread.alive?).to be(false)
  end
end
