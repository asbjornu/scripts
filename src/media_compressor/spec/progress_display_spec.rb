# frozen_string_literal: true

RSpec.describe MediaCompressor::ProgressDisplay do
  let(:writes) { [] }
  let(:io) do
    double('io', tty?: true, winsize: [24, 100]).tap do |io|
      allow(io).to receive(:write) do |text|
        writes << text
        text.bytesize
      end
      allow(io).to receive(:puts) { |text| writes << "#{text}\n" }
      allow(io).to receive(:flush)
    end
  end
  let(:style) { MediaCompressor::Style.new(false) }
  let(:plan) do
    MediaCompressor::Plan.new(
      source: '/a/b/c.jpg', target: '/a/b/c.heic', category: :image,
      kind: :image, source_size: 100, in_place: false
    )
  end
  let(:other_plan) do
    MediaCompressor::Plan.new(
      source: '/a/b/d.jpg', target: '/a/b/d.heic', category: :image,
      kind: :image, source_size: 100, in_place: false
    )
  end

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('TERM').and_return('xterm-256color')
    allow(MediaCompressor::ProgressTicker).to receive(:new).and_return(double(stop: nil))
  end

  it 'limits visible active rows to the terminal height' do
    third_plan = MediaCompressor::Plan.new(
      source: '/a/b/e.jpg', target: '/a/b/e.heic', category: :image,
      kind: :image, source_size: 100, in_place: false
    )
    allow(io).to receive(:winsize).and_return([3, 100])
    display = described_class.new(io: io, slots: 4, style: style)
    display.start(0, plan, 1, 4)
    display.start(1, other_plan, 2, 4)
    display.start(2, third_plan, 3, 4)
    writes.clear

    display.update(0, :encoding, 0.5, 'encoding')

    expect(writes.length).to eq(1)
    expect(writes.first.scan("\e[K\n").length).to eq(2)
    expect(writes.first).not_to include('e.jpg')
    display.close
  end

  it 'closes the terminal region when ticker shutdown is interrupted' do
    ticker = double('ticker')
    allow(ticker).to receive(:stop) { raise Interrupt }
    allow(MediaCompressor::ProgressTicker).to receive(:new).and_return(ticker)
    display = described_class.new(io: io, slots: 1, style: style)
    display.start(0, plan, 1, 1)
    writes.clear

    expect { display.close }.to raise_error(Interrupt)
    expect(writes.join).to include("\e[?25h")
  end

  it 'commits a finished row above remaining active rows without clearing first' do
    display = described_class.new(io: io, slots: 2, style: style)
    display.start(0, plan, 1, 2)
    display.start(1, other_plan, 2, 2)
    writes.clear

    display.complete(0, ['[   1/   2] image     converted'])

    expect(writes.length).to eq(1)
    expect(writes.first).to include('converted')
    expect(writes.first).to include('d.jpg')
    expect(writes.first).not_to include("\r\e[2K")
    display.close
  end
end
