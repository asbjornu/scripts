# frozen_string_literal: true

RSpec.describe MediaCompressor::JobLimits do
  def plan(category)
    MediaCompressor::Plan.new(source: "/tmp/#{category}", category: category)
  end

  it 'leaves two cores free and caps video workers at a quarter when jobs is automatic' do
    allow(Etc).to receive(:nprocessors).and_return(8)
    plans = [plan(:video), plan(:image), plan(:audio)]

    limits = described_class.new(nil, plans)

    expect(limits.auto?).to be(true)
    expect([limits.total, limits.media, limits.video]).to eq([6, 6, 1])
    expect(limits.media_jobs.map { |job, _| job.category }).to eq(%i[image audio])
    expect(limits.video_jobs.map { |job, _| job.category }).to eq([:video])
    expect([limits.media_workers, limits.video_workers]).to eq([2, 1])
    expect(limits.slots).to eq(3)
  end

  it 'caps video workers at a quarter of the available cores on larger machines' do
    allow(Etc).to receive(:nprocessors).and_return(20)
    plans = Array.new(8) { plan(:video) }

    limits = described_class.new(nil, plans)

    expect([limits.total, limits.media, limits.video]).to eq([18, 18, 4])
    expect(limits.video_workers).to eq(4)
  end

  it 'uses the explicit limit for every category' do
    plans = [plan(:video), plan(:image), plan(:audio), plan(:image)]

    limits = described_class.new(2, plans)

    expect(limits.auto?).to be(false)
    expect([limits.total, limits.media, limits.video]).to eq([2, 2, 2])
    expect([limits.media_workers, limits.video_workers]).to eq([2, 1])
    expect(limits.slots).to eq(3)
  end

  it 'still uses one worker on machines with only two cores' do
    allow(Etc).to receive(:nprocessors).and_return(2)
    limits = described_class.new(nil, [plan(:image)])

    expect([limits.total, limits.media, limits.video]).to eq([1, 1, 1])
  end

  it 'returns no slots when there are no plans' do
    expect(described_class.new(4, []).slots).to eq(0)
  end
end
