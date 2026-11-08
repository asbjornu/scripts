# frozen_string_literal: true

RSpec.describe MediaCompressor::TerminalWidth do
  it 'measures and truncates additional wide Unicode characters' do
    expect(described_class.width('⌚')).to eq(2)
    expect(described_class.width('☕')).to eq(2)
    expect(described_class.width('a⌚☕')).to eq(5)
    line = described_class.truncate('a⌚⌚', 4)

    expect(described_class.width(line)).to be <= 4
    expect(line).to end_with('…')
  end

  it 'uses an ASCII fast path without Unicode range checks' do
    expect(MediaCompressor::UnicodeWidth).not_to receive(:zero_width?)
    expect(MediaCompressor::UnicodeWidth).not_to receive(:wide?)
    expect(MediaCompressor::UnicodeWidth).not_to receive(:width)

    expect(described_class.width('plain-ascii.jpg')).to eq(15)
  end

  it 'measures emoji presentation sequences and grapheme clusters as two cells' do
    expect(described_class.width('❤️')).to eq(2)
    expect(described_class.width('❤️.jpg')).to eq(6)
    expect(described_class.width('👩‍💻')).to eq(2)
    expect(described_class.width('👍🏽')).to eq(2)
    expect(described_class.take_prefix('👩‍💻x', 2)).to eq('👩‍💻')
    expect(described_class.take_suffix('x👍🏽', 2)).to eq('👍🏽')
  end

  it 'keeps emoji presentation sequences intact when truncating' do
    expect(described_class.take_prefix('❤️x', 1)).to eq('')
    expect(described_class.take_prefix('❤️x', 2)).to eq('❤️')
    expect(described_class.take_suffix('x❤️', 2)).to eq('❤️')
    expect(described_class.truncate('x❤️y', 2)).to eq('x…')
  end
end
