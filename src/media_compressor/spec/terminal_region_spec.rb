# frozen_string_literal: true

RSpec.describe MediaCompressor::TerminalRegion do
  let(:writes) { [] }
  let(:io) do
    double('io').tap do |io|
      allow(io).to receive(:write) do |text|
        writes << text
        text.bytesize
      end
      allow(io).to receive(:puts) { |text| writes << "#{text}\n" }
      allow(io).to receive(:flush)
      allow(io).to receive(:winsize).and_return([24, 100])
    end
  end
  let(:region) { described_class.new(io) }

  it 'redraws active lines in one write without erasing them first' do
    region.draw(['job one', 'job two'])
    writes.clear

    region.draw(['job one 50%', 'job two'])

    expect(writes.length).to eq(1)
    expect(writes.first).to include("\e[2A")
    expect(writes.first).to include("\rjob one 50%\e[K\n")
    expect(writes.first).not_to include("\r\e[2K")
    expect(writes.first).not_to include("\e[J")
  end

  it 'commits finished lines and clears only excess rows when active rows shrink' do
    region.draw(['job one', 'job two'])
    writes.clear
    region.commit(['done one'], ['job two'])
    expect(writes.first).to eq("\e[2A\rdone one\e[K\n\rjob two\e[K\n")

    region.draw(['job one', 'job two'])
    writes.clear
    region.commit([], ['job two'])
    expect(writes.first).to eq("\e[2A\rjob two\e[K\n\r\e[2K\n\e[1A")
  end

  it 'limits active rows to the terminal height minus the cursor row' do
    allow(io).to receive(:winsize).and_return([3, 100])

    region.draw(%w[one two three four])
    expect(writes.join).not_to include('three')

    writes.clear
    region.draw(%w[a b c d])
    expect(writes.first).to include("\e[2A")
    expect(writes.first).to include('a')
    expect(writes.first).to include('b')
    expect(writes.first).not_to include('c')
  end

  it 'tracks only rendered rows after terminal resizing' do
    allow(io).to receive(:winsize).and_return([4, 100])
    region.draw(%w[one two three four])
    writes.clear

    allow(io).to receive(:winsize).and_return([2, 100])
    region.draw(%w[one two three four])
    expect(writes.first).to include("\e[1A")
    expect(writes.first).to include('one')
    expect(writes.first).not_to include('two')

    writes.clear
    allow(io).to receive(:winsize).and_return([4, 100])
    region.draw(%w[a b c d])
    expect(writes.first).to include("\e[1A")
    expect(writes.first).to include('c')
    expect(writes.first).not_to include('d')

    writes.clear
    region.draw(%w[x y z])
    expect(writes.first).to include("\e[3A")
  end

  it 'erases only rows narrower than the terminal and ignores color sequences' do
    allow(io).to receive(:winsize).and_return([24, 10])

    region.draw(['0123456789'])
    expect(writes.first).to include("\r0123456789\n")
    expect(writes.first).not_to include("0123456789\e[K")

    writes.clear
    region.draw(["\e[36m0123456789\e[0m"])
    expect(writes.first).to include("\r\e[36m0123456789\e[0m\n")
    expect(writes.first).not_to include("\e[K")

    writes.clear
    region.draw(['short'])
    expect(writes.first).to include("\rshort\e[K\n")
  end

  it 'clears the active block and restores the cursor on close' do
    region.draw(['job one'])
    writes.clear

    region.close

    expect(writes.join).to include("\e[1A\r\e[2K\n\e[1A")
    expect(writes.join).to include("\e[?25h")
  end
end
