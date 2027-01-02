# frozen_string_literal: true

require 'timeout'

RSpec.describe MediaCompressor::PlanRunner do
  def options(jobs)
    MediaCompressor::Options.new(jobs: jobs)
  end

  it 'runs path work concurrently while preserving input order' do
    gate = Queue.new
    entered = Queue.new
    worker = Thread.new do
      described_class.new(options(2)).run(%w[first second]) do |path|
        entered << path
        gate.pop
        path.upcase
      end
    end

    begin
      expect(Timeout.timeout(2) { [entered.pop, entered.pop] }).to contain_exactly('first', 'second')
    ensure
      2.times { gate << true }
    end
    expect(worker.value).to eq(%w[FIRST SECOND])
  end

  it 'reports completion progress' do
    updates = []

    described_class.new(options(2)).run(%w[a b], progress: ->(done, total) { updates << [done, total] }) do |path|
      path
    end

    expect(updates).to eq([[1, 2], [2, 2]])
  end

  it 'reports progress in monotonically increasing order' do
    updates = []

    described_class.new(options(4)).run(Array.new(200) { |index| index }, progress: lambda { |done, total|
      updates << [done, total]
    }) { |value| value }

    expect(updates).to eq((1..200).map { |done| [done, 200] })
  end

  it 'runs sequentially with one worker' do
    updates = []

    results = described_class.new(options(1)).run(
      %w[a b], progress: ->(done, total) { updates << [done, total] }, &:upcase
    )

    expect(results).to eq(%w[A B])
    expect(updates).to eq([[1, 2], [2, 2]])
  end
end
