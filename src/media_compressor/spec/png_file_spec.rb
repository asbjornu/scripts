# frozen_string_literal: true

require 'zlib'

RSpec.describe MediaCompressor::PngFile do
  around do |example|
    Dir.mktmpdir('mc-png-file') do |dir|
      @dir = dir
      example.run
    end
  end

  def chunk(type, data)
    [data.bytesize].pack('N') + type.b + data + [Zlib.crc32(type + data)].pack('N')
  end

  it 'streams IDAT payloads in bounded blocks' do
    payload = 'x' * ((MediaCompressor::PngFile::BLOCK_SIZE * 2) + 100)
    path = File.join(@dir, 'large.png')
    File.binwrite(path, "#{MediaCompressor::PngFile::SIGNATURE}#{chunk('IDAT', payload)}#{chunk('IEND', '')}")
    blocks = []

    described_class.each_chunk(path) do |type, data|
      blocks << data if type == 'IDAT'
    end

    expect(blocks.length).to be > 2
    expect(blocks.map(&:bytesize)).to all(be <= MediaCompressor::PngFile::BLOCK_SIZE)
    expect(blocks.join).to eq(payload)
  end

  it 'rejects invalid IHDR lengths before reading the payload' do
    expect(described_class).not_to receive(:read_exact)

    [0, 12, 14, 1_000_000].each do |length|
      path = File.join(@dir, "bad-ihdr-#{length}.png")
      header = "#{[length].pack('N')}IHDR"
      payload = length <= 14 ? 'x' * length : ''
      File.binwrite(path, "#{MediaCompressor::PngFile::SIGNATURE}#{header}#{payload}")
      chunks = []

      expect(described_class.each_chunk(path) { |type, data| chunks << [type, data] }).to be(false)
      expect(chunks).to be_empty
    end
  end
end
