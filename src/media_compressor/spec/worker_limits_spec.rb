# frozen_string_literal: true

RSpec.describe MediaCompressor::WorkerLimits do
  it 'reserves two cores, keeps at least one worker, and falls back when detection fails' do
    allow(Etc).to receive(:nprocessors).and_return(8)
    expect(described_class.automatic).to eq(6)

    allow(Etc).to receive(:nprocessors).and_return(3)
    expect(described_class.automatic).to eq(1)

    allow(Etc).to receive(:nprocessors).and_return(2)
    expect(described_class.automatic).to eq(1)

    allow(Etc).to receive(:nprocessors).and_raise(StandardError, 'unavailable')
    expect(described_class.automatic).to eq(1)
  end
end
