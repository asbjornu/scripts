# frozen_string_literal: true

RSpec.describe MediaCompressor::Reporter do
  let(:options) do
    MediaCompressor::Options.new(
      apply: true, keep_originals: false, reencode: false,
      verbose: false, photos_libraries: []
    )
  end
  let(:plan) do
    MediaCompressor::Plan.new(
      source: '/a/b/c.jpg', target: '/a/b/c.heic', category: :image,
      kind: :image, source_size: 100, in_place: false
    )
  end
  let(:result) do
    MediaCompressor::Result.new(
      plan: plan, status: :converted, target: plan.target,
      source_size: 100, target_size: 50
    )
  end

  it 'records probe and planning failures as failures' do
    reporter = described_class.new(options, 0, style: MediaCompressor::Style.new(false))
    probe_skip = MediaCompressor::Skip.new(source: '/a/b.mkv', reason: :probe_failed, message: 'probe failed')
    plan_skip = MediaCompressor::Skip.new(source: '/a/c.mkv', reason: :planning_failed, message: 'planning failed')

    expect do
      reporter.skip(probe_skip)
      reporter.skip(plan_skip)
    end.to output(/probe failed.*planning failed/m).to_stderr
    expect(reporter.failed?).to be(true)
    expect(reporter.counts[:failed]).to eq(2)
    expect(reporter.skip_counts).to be_empty
    expect(reporter.failures.map(&:message)).to eq(['probe failed', 'planning failed'])
  end

  it 'serializes concurrent result recording' do
    reporter = described_class.new(options, 10, style: MediaCompressor::Style.new(false))
    lines = Array.new(10) { Thread.new { reporter.result_messages(result).first.last } }.map(&:value)
    positions = lines.map { |line| line[%r{\[\s*(\d+)/}, 1].to_i }.sort

    expect(positions).to eq((1..10).to_a)
  end
end
