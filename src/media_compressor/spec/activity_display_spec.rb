# frozen_string_literal: true

RSpec.describe MediaCompressor::ActivityDisplay do
  let(:style) { MediaCompressor::Style.new(false) }

  before do
    allow(ENV).to receive(:[]).and_call_original
    allow(ENV).to receive(:[]).with('TERM').and_return('xterm-256color')
  end

  it 'draws an updating activity line on a TTY' do
    writes = []
    io = double('io', tty?: true, winsize: [24, 80])
    allow(io).to receive(:write) { |text| writes << text }
    allow(io).to receive(:flush)
    allow(MediaCompressor::ProgressTicker).to receive(:new).and_return(double(stop: nil))

    display = described_class.new(io: io, style: style)
    display.update('Scanning: 12 files, 3 directories')
    display.finish

    expect(writes.join).to include('Scanning: 12 files, 3 directories')
  end

  it 'closes the terminal region when ticker shutdown is interrupted' do
    writes = []
    io = double('io', tty?: true, winsize: [24, 80])
    allow(io).to receive(:write) { |text| writes << text }
    allow(io).to receive(:flush)
    ticker = double('ticker')
    allow(ticker).to receive(:stop) { raise Interrupt }
    allow(MediaCompressor::ProgressTicker).to receive(:new).and_return(ticker)
    display = described_class.new(io: io, style: style)
    display.update('Scanning: 1 files')
    writes.clear

    expect { display.finish }.to raise_error(Interrupt)
    expect(writes.join).to include("\e[?25h")
  end

  it 'prints periodic progress lines when output is not a TTY' do
    io = double('io', tty?: false, flush: nil)
    allow(io).to receive(:puts)
    now = Time.at(0)
    allow(Time).to receive(:now) { now }
    expect(MediaCompressor::ProgressTicker).not_to receive(:new)

    display = described_class.new(io: io, style: style)
    display.update('Scanning: 1 files')
    expect(io).not_to have_received(:puts)
    now = Time.at(3)
    display.update('Scanning: 2 files')

    expect(io).to have_received(:puts).with(/Scanning: 2 files/)
    display.finish
  end
end
