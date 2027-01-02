# frozen_string_literal: true

RSpec.describe MediaCompressor::WorkerPool do
  it 'runs work items across workers' do
    results = []
    mutex = Mutex.new
    pool = described_class.new(2)

    pool.run((1..5).to_a) do |_slot, item, index|
      mutex.synchronize { results << [item, index] }
    end

    expect(results.sort).to eq((1..5).map { |value| [value, value - 1] })
  end

  it 'copies the case-sensitivity cache and probe policy into each worker' do
    observed = []
    directory = '/tmp/media'
    MediaCompressor::Paths.with_case_sensitivity_cache(probe: false) do
      Thread.current[:media_compressor_case_cache][directory] = true
      described_class.new(1).run([1, 2]) do
        observed << [
          Thread.current[:media_compressor_case_cache][directory],
          Thread.current[:media_compressor_case_probe],
          Thread.current[:media_compressor_case_cache].object_id
        ]
      end
    end

    expect(observed.map { |entry| entry[0] }).to eq([true, true])
    expect(observed.map { |entry| entry[1] }).to eq([false, false])
    expect(observed.map { |entry| entry[2] }.uniq.length).to eq(1)
  end

  it 'stops started workers when startup fails after creating a worker' do
    [[Interrupt, true], [ThreadError, false]].each do |error, include_second|
      pool = described_class.new(2)
      first = double('first')
      second = double('second')
      calls = 0
      stopped = nil
      allow(pool).to receive(:worker_thread) do |_slot, _queue, _work|
        calls += 1
        if calls == 2 && error == Interrupt
          Thread.current.raise(Interrupt)
        elsif calls == 2
          raise ThreadError, 'no threads'
        end

        calls == 1 ? first : second
      end
      allow(MediaCompressor::WorkerStopper).to receive(:stop) { |threads| stopped = threads }

      expect { pool.run(%i[a b c]) { nil } }.to raise_error(error)
      expect(stopped).to eq(include_second ? [first, second] : [first])
    end
  end
end
