# frozen_string_literal: true

RSpec.describe MediaCompressor::JobRunner do
  it 'stops workers before waiting for child processes on cancellation' do
    limits = double('limits', slots: 1)
    converter = double('converter')
    progress = double('progress')
    reporter = double('reporter')
    runner = described_class.new(limits, converter, progress, reporter)
    threads = [double('thread')]
    events = []
    allow(runner).to receive(:start_workers) { |list| list.concat(threads) }
    allow(runner).to receive(:join_workers).and_raise(Interrupt)
    allow(converter).to receive(:request_cancel) { events << :request_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:signal) { |value| events << [:signal, value] }
    allow(converter).to receive(:finish_cancel) { events << :finish_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:finish) { |value| events << [:finish, value] }

    expect { runner.run }.to raise_error(Interrupt)
    expect(events).to eq([:request_cancel, [:signal, threads], :finish_cancel, [:finish, threads]])
  end

  it 'finishes cancellation cleanup when interrupted again' do
    limits = double('limits', slots: 1)
    converter = double('converter')
    runner = described_class.new(limits, converter, double('progress'), double('reporter'))
    threads = [double('thread')]
    events = []
    allow(runner).to receive(:start_workers) { |list| list.concat(threads) }
    allow(runner).to receive(:join_workers).and_raise(Interrupt)
    allow(converter).to receive(:request_cancel)
    allow(MediaCompressor::WorkerStopper).to receive(:signal)
    allow(converter).to receive(:finish_cancel)
    allow(MediaCompressor::WorkerStopper).to receive(:finish) do |_value|
      events << :finish_started
      Thread.current.raise(Interrupt)
      events << :finish_done
    end

    expect { runner.run }.to raise_error(Interrupt)
    expect(events).to eq(%i[finish_started finish_done])
  end

  it 'cleans up started workers when interrupted during startup' do
    limits = double('limits', slots: 1)
    converter = double('converter')
    runner = described_class.new(limits, converter, double('progress'), double('reporter'))
    worker = double('worker')
    events = []
    allow(runner).to receive(:start_workers) do |list|
      list << worker
      Thread.current.raise(Interrupt)
    end
    allow(converter).to receive(:request_cancel) { events << :request_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:signal) { |value| events << [:signal, value] }
    allow(converter).to receive(:finish_cancel) { events << :finish_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:finish) { |value| events << [:finish, value] }

    expect { runner.run }.to raise_error(Interrupt)
    expect(events).to eq([:request_cancel, [:signal, [worker]], :finish_cancel, [:finish, [worker]]])
  end

  it 'cleans up started workers when startup raises a thread error' do
    limits = double('limits', slots: 1)
    converter = double('converter')
    runner = described_class.new(limits, converter, double('progress'), double('reporter'))
    worker = double('worker')
    events = []
    allow(runner).to receive(:start_workers) do |list|
      list << worker
      raise ThreadError, 'no threads'
    end
    allow(converter).to receive(:request_cancel) { events << :request_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:signal) { |value| events << [:signal, value] }
    allow(converter).to receive(:finish_cancel) { events << :finish_cancel }
    allow(MediaCompressor::WorkerStopper).to receive(:finish) { |value| events << [:finish, value] }

    expect { runner.run }.to raise_error(ThreadError)
    expect(events).to eq([:request_cancel, [:signal, [worker]], :finish_cancel, [:finish, [worker]]])
  end
end
