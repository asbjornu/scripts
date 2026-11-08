# frozen_string_literal: true

RSpec.describe MediaCompressor::StatusTable do
  let(:table) { described_class.new(MediaCompressor::Style.new(false)) }
  let(:source) { File.join(Dir.home, 'Dropbox', 'Pictures', 'Originals', 'Solskogen', '2018', 'DSC_0030.JPG') }
  let(:target) { File.join(Dir.home, 'Dropbox', 'Pictures', 'Originals', 'Solskogen', '2018', 'DSC_0030.heic') }
  let(:plan) do
    MediaCompressor::Plan.new(
      source: source, target: target, category: :image, kind: :image,
      source_size: 4_600_000, in_place: false
    )
  end
  let(:job) do
    { plan: plan, index: 12, total: 3110, phase: :converting, detail: 'converting', fraction: 0.52 }
  end
  let(:converted) do
    MediaCompressor::Result.new(
      plan: plan, status: :converted, target: target,
      source_size: 4_600_000, target_size: 1_600_000
    )
  end
  let(:skipped) do
    MediaCompressor::Result.new(
      plan: plan, status: :skipped, source_size: 4_600_000, target_size: 4_700_000,
      message: 'output is not smaller; original kept'
    )
  end
  let(:failed) do
    MediaCompressor::Result.new(
      plan: plan, status: :failed, source_size: 4_600_000,
      message: 'ffmpeg failed: encode failed'
    )
  end

  def rows(width)
    [
      table.active(job, width, Time.at(0)),
      table.converted(converted, 12, 3110, width),
      table.skipped(skipped, 12, 3110, width),
      table.failed(failed, 12, 3110, width)
    ]
  end

  it 'keeps the path column fixed across active and finished rows' do
    short_source = '/a/b/c.jpg'
    short_plan = MediaCompressor::Plan.new(
      source: short_source, target: '/a/b/c.heic', category: :image, kind: :image,
      source_size: 4_600_000, in_place: false
    )
    job[:plan] = short_plan
    [converted, skipped, failed].each { |result| result.plan = short_plan }

    [100, 80, 50].each do |width|
      lines = rows(width)
      expect(lines.map(&:length).max).to be <= width
      expect(lines.map { |line| line.index(short_source) }.uniq).to eq([lines.first.index(short_source)])
      expect(lines.first.index(short_source)).not_to be_nil
    end

    converted_row = table.converted(converted, 12, 3110, 80)
    expect(converted_row).to include("#{short_source} → c.heic")
  end

  it 'fits abbreviated rows inside each terminal width' do
    [120, 100, 80, 64, 50].each do |width|
      lines = rows(width)

      expect(lines.map(&:length).max).to be <= width
      expect(table.converted(converted, 12, 3110, width)).to include(' → ')
      expect(lines.first).to start_with('[  12/3110]')
      expect(lines.first).to include('converting')
      expect(lines[3]).to include('failed')
    end
  end

  it 'fits wide and control-character paths within the terminal width' do
    source = "/a/写真写真写真/evil\e[31m\nname.jpg"
    plan = MediaCompressor::Plan.new(
      source: source, target: '/a/写真写真写真/evil.heic', category: :image,
      kind: :image, source_size: 100, in_place: false
    )
    result = MediaCompressor::Result.new(
      plan: plan, status: :converted, target: plan.target,
      source_size: 100, target_size: 50
    )

    [100, 80, 50].each do |width|
      line = table.converted(result, 1, 2, width)

      expect(MediaCompressor::TerminalText.display_width(line)).to be <= width
      expect(line).not_to include("\e")
      expect(line).not_to include("\n")
    end
  end

  it 'uses full paths and the target filename when not a TTY' do
    display_path = MediaCompressor::Paths.display_path(source)
    lines = rows(nil)

    expect(lines.first).to include(display_path)
    expect(lines[1]).to include("#{display_path} → #{File.basename(target)}")
    expect(lines[2]).to include(display_path)
    expect(lines[3]).to include(display_path)
  end
end
