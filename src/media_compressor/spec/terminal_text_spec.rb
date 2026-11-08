# frozen_string_literal: true

RSpec.describe MediaCompressor::TerminalText do
  describe 'display width and sanitization' do
    it 'measures and truncates wide characters within the cell width' do
      expect(described_class.display_width('写真.jpg')).to eq(8)
      expect(described_class.display_width('😀.jpg')).to eq(6)
      line = described_class.truncate('写真写真写真', 7)

      expect(described_class.display_width(line)).to be <= 7
      expect(line).to end_with('…')
    end

    it 'escapes terminal control characters' do
      line = described_class.sanitize("bad\e[31m\nname")

      expect(line).to eq('bad\\e[31m\\nname')
      expect(line).not_to include("\e")
      expect(line).not_to include("\n")
    end

    it 'abbreviates wide paths within the requested cell width' do
      line = described_class.abbreviate_path('/a/写真写真写真/photo.jpg', 16)

      expect(described_class.display_width(line)).to be <= 16
      expect(line).to end_with('.jpg')
    end
  end

  describe '.with_target' do
    it 'abbreviates the source and long target while preserving extensions' do
      path = '/Users/me/Pictures/Originals/Black Valley/2024/2b6c9a8f-9457-404a-89ff-53f19edc96e8.jpg'
      source_line = described_class.with_target(path, 'DSC_0030.heic', 60)
      target_line = described_class.with_target('/a/b/very-long-source-filename.jpg', 'a-very-long-result-filename.heic', 40)

      expect(source_line.length).to be <= 60
      expect(source_line).to include(' → DSC_0030.heic')
      expect(source_line).to include('.jpg')
      expect(target_line.length).to be <= 40
      expect(target_line).to include(' → ')
      expect(target_line).to end_with('.heic')
    end

    it 'keeps both names intact when there is enough room' do
      expect(described_class.with_target('/a/b/c.jpg', 'c.heic', 80)).to eq('/a/b/c.jpg → c.heic')
      expect(described_class.with_target('/a/b/c.jpg', 'c.heic', nil)).to eq('/a/b/c.jpg → c.heic')
    end
  end
end
