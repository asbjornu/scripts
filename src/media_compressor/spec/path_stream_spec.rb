# frozen_string_literal: true

require 'stringio'

RSpec.describe MediaCompressor::PathStream do
  it 'reads quoted, blank, duplicate, and BOM-prefixed paths' do
    input = StringIO.new("\uFEFF\"/tmp/a b.jpg\"\n'/tmp/c.jpg'\n\n/tmp/a b.jpg\n")

    expect(described_class.read(input)).to eq(['/tmp/a b.jpg', '/tmp/c.jpg'])
  end

  it 'preserves whitespace in unquoted paths and handles empty input' do
    expect(described_class.read(StringIO.new("/tmp/photo.jpg \n/tmp/ photo.jpg\n")))
      .to eq(['/tmp/photo.jpg ', '/tmp/ photo.jpg'])
    expect(described_class.read(StringIO.new(''))).to eq([])
  end

  it 'keeps literal relative filenames for quoted and tilde-prefixed inputs' do
    Dir.mktmpdir do |dir|
      literal = File.join(dir, "'photo.jpg'")
      File.write(literal, 'literal')
      File.write(File.join(dir, 'photo.jpg'), 'plain')

      result, tilde_result, tilde_expected = Dir.chdir(dir) do
        [
          described_class.read(StringIO.new("'photo.jpg'\n")),
          described_class.read(StringIO.new("~$report.jpg\n\"~$quoted.jpg\"\n")),
          [File.join(Dir.pwd, '~$report.jpg'), File.join(Dir.pwd, '~$quoted.jpg')]
        ]
      end

      expect(result).to eq([File.realpath(literal)])
      expect(tilde_result).to eq(tilde_expected)
    end
  end
end
