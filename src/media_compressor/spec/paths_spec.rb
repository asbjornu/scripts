# frozen_string_literal: true

require 'fileutils'

RSpec.describe MediaCompressor::Paths do
  around do |example|
    Dir.mktmpdir('mc-paths') do |dir|
      @dir = dir
      example.run
    end
  end

  describe '.output_target' do
    it 'maps videos to MP4, audio to FLAC and images to HEIC' do
      expect(described_class.output_target('/tmp/clip.mkv', :video)).to eq('/tmp/clip.mp4')
      expect(described_class.output_target('/tmp/clip.mp4', :video)).to eq('/tmp/clip.mp4')
      expect(described_class.output_target('/tmp/sound.wav', :audio)).to eq('/tmp/sound.flac')
      expect(described_class.output_target('/tmp/photo.jpeg', :image)).to eq('/tmp/photo.heic')
    end
  end

  describe '.source_extension_target' do
    it 'keeps the source extension before the target extension' do
      expect(described_class.source_extension_target('/tmp/song.aiff', :audio)).to eq('/tmp/song.aiff.flac')
      expect(described_class.source_extension_target('/tmp/clip.mov', :video)).to eq('/tmp/clip.mov.mp4')
      expect(described_class.source_extension_target('/tmp/photo.jpeg', :image)).to eq('/tmp/photo.jpeg.heic')
      expect(described_class.source_extension_target('/tmp/clip.mp4', :video, '/tmp/clip.compressed.mp4'))
        .to eq('/tmp/clip.compressed.mp4.mp4')
    end
  end

  describe '.photos_library?' do
    it 'detects Apple Photos libraries by extension and configured roots' do
      expect(described_class.photos_library?('/Users/me/Pictures/Photos Library.photoslibrary/originals/a.jpg', [])).to be(true)
      expect(described_class.photos_library?('/data/library/a.jpg', ['/data/library'])).to be(true)
      expect(described_class.photos_library?('/data/library-other/a.jpg', ['/data/library'])).to be(false)
      expect(described_class.photos_library?('/Users/me/photo.jpg', ['/'])).to be(true)
    end

    it 'resolves symlinked directories and configured library roots' do
      originals = File.join(@dir, 'Photos Library.photoslibrary', 'originals')
      FileUtils.mkdir_p(originals)
      link = File.join(@dir, 'link')
      File.symlink(File.dirname(originals), link)
      library = File.join(@dir, 'library')
      FileUtils.mkdir_p(library)
      library_link = File.join(@dir, 'library-link')
      File.symlink(library, library_link)

      expect(described_class.photos_library?(File.join(link, 'originals', 'photo.jpg'), [])).to be(true)
      expect(described_class.photos_library?(File.join(link, 'originals', 'missing.jpg'), [])).to be(true)
      expect(described_class.photos_library?(File.join(library, 'photo.jpg'), [library_link])).to be(true)
    end
  end

  describe '.project_package?' do
    it 'detects macOS package directories and their contents through symlinks' do
      expect(described_class.project_package?('/Users/me/Music/Ideas.band/Media/Audio Files/take.caf')).to be(true)
      expect(described_class.project_package?('/Users/me/Music/Ideas.BAND/Media/take.caf')).to be(true)
      expect(described_class.project_package?('/Users/me/Music/Ideas.band/Media')).to be(true)
      expect(described_class.project_package?('/Users/me/Music/Song.logicx/Media/take.caf')).to be(true)
      expect(described_class.project_package?('/Users/me/Movies/Project.rcproject/Proxies/clip.mp4')).to be(true)
      expect(described_class.project_package?('/Users/me/Movies/TV/Media.localized/Home Videos/clip.mp4')).to be(true)
      expect(described_class.project_package?('/Users/me/Documents/Notes.rtfd/TXT.rtf')).to be(true)
      expect(described_class.project_package?('/Users/me/Music/take.caf')).to be(false)
      expect(described_class.project_package?('/Users/me/Music/ordinary.folder/take.caf')).to be(false)

      media = File.join(@dir, 'Ideas.band', 'Media')
      FileUtils.mkdir_p(media)
      link = File.join(@dir, 'link')
      File.symlink(File.dirname(media), link)

      expect(described_class.project_package?(File.join(link, 'Media', 'take.caf'))).to be(true)
    end
  end

  describe '.excluded_path?' do
    it 'matches literal and resolved paths inside excluded roots' do
      allowed = File.join(@dir, 'allowed.jpg')
      excluded = File.join(@dir, 'skip')
      nested = File.join(excluded, 'clip.jpg')
      FileUtils.mkdir_p(excluded)
      File.write(allowed, 'x')
      File.write(nested, 'x')

      expect(described_class.excluded_path?(nested, [excluded])).to be(true)
      expect(described_class.excluded_path?(allowed, [excluded])).to be(false)
      expect(described_class.excluded_path?(allowed, [])).to be(false)
    end

    it 'matches case and Unicode variants of missing paths on case-insensitive filesystems' do
      allow(described_class).to receive(:case_insensitive_directory?).and_return(true)
      directory = File.join(@dir, 'media')
      FileUtils.mkdir_p(directory)

      expect(
        described_class.excluded_path?(
          File.join(directory, 'Photo.heic'), [File.join(directory, 'photo.heic')]
        )
      ).to be(true)
      expect(
        described_class.excluded_path?(
          File.join(directory, "caf\u00e9.heic"), [File.join(directory, "cafe\u0301.heic")]
        )
      ).to be(true)
    end

    it 'checks exclusions without creating case-sensitivity probes' do
      directory = File.join(@dir, 'media')
      FileUtils.mkdir_p(directory)
      File.write(File.join(directory, 'source.jpg'), 'x')
      expect(File).not_to receive(:open)

      described_class.excluded_path?(
        File.join(directory, 'Photo.heic'), [File.join(directory, 'photo.heic')]
      )
    end
  end

  describe '.identity' do
    it 'folds case and Unicode variants for missing paths' do
      allow(described_class).to receive(:case_insensitive_directory?).and_return(true)
      first = File.join(@dir, 'photo.heic')
      second = File.join(@dir, 'PHOTO.heic')
      composed = File.join(@dir, "caf\u00e9.heic")
      decomposed = File.join(@dir, "cafe\u0301.heic")

      expect(described_class.identity(first)).to eq(described_class.identity(second))
      expect(described_class.identity(composed)).to eq(described_class.identity(decomposed))
    end

    it 'identifies hard-linked files by inode but keeps directory entries distinct' do
      first = File.join(@dir, 'a.heic')
      second = File.join(@dir, 'b.heic')
      File.write(first, 'converted')
      File.link(first, second)

      expect(described_class.identity(first)).to eq(described_class.identity(second))
      expect(described_class.entry_identity(first)).not_to eq(described_class.entry_identity(second))
    end

    it 'resolves dangling symlinks' do
      target = File.join(@dir, 'clip.mp4')
      link = File.join(@dir, 'report.json')
      File.symlink(target, link)

      expect(described_class.resolved_path(link)).to eq(File.join(File.realpath(@dir), 'clip.mp4'))
    end
  end

  describe '.case_insensitive_directory?' do
    it 'conservatively handles unavailable probes, symlinks, and ambiguous entries' do
      symlinks = File.join(@dir, 'symlinks')
      unknown = File.join(@dir, 'unknown')
      variants = File.join(@dir, 'variants')
      [symlinks, unknown, variants].each { |directory| FileUtils.mkdir_p(directory) }
      allow(File).to receive(:open).and_raise(Errno::EACCES, 'probe denied')
      allow(Dir).to receive(:children).and_call_original
      allow(Dir).to receive(:children).with(symlinks).and_return(%w[dangling visible])
      allow(Dir).to receive(:children).with(unknown).and_return(['dangling'])
      allow(Dir).to receive(:children).with(variants).and_return(%w[clip CLIP])
      allow(File).to receive(:symlink?).and_call_original
      allow(File).to receive(:symlink?).with(File.join(symlinks, 'dangling')).and_return(true)
      allow(File).to receive(:symlink?).with(File.join(symlinks, 'visible')).and_return(false)
      allow(File).to receive(:symlink?).with(File.join(unknown, 'dangling')).and_return(true)
      allow(File).to receive(:symlink?).with(File.join(variants, 'clip')).and_return(false)

      expect(described_class.case_insensitive_directory?(symlinks)).to be(false)
      expect(described_class.case_insensitive_directory?(unknown)).to be(true)
      expect(described_class.case_insensitive_directory?(variants)).to be(false)
    end

    it 'does not create probes in non-mutating mode' do
      directory = File.join(@dir, 'empty')
      FileUtils.mkdir_p(directory)
      expect(File).not_to receive(:open)

      result = described_class.with_case_sensitivity_cache(probe: false) do
        described_class.case_insensitive_directory?(directory)
      end

      expect(result).to be(true)
    end

    it 'caches results per directory within a case-sensitivity pass' do
      allow(File).to receive(:open).and_raise(Errno::EACCES, 'probe denied')
      allow(Dir).to receive(:children).and_return([])
      expect(described_class).to receive(:probe_case_insensitivity).once.and_return(false)

      described_class.with_case_sensitivity_cache do
        expect(described_class.identity(File.join(@dir, 'one.heic'))).not_to eq(nil)
        expect(described_class.identity(File.join(@dir, 'two.heic'))).not_to eq(nil)
      end
    end

    it 'does not infer case sensitivity from a sibling in the parent directory' do
      directory = File.join(@dir, 'Media')
      FileUtils.mkdir_p(directory)
      allow(File).to receive(:open).and_raise(Errno::EACCES, 'probe denied')
      allow(Dir).to receive(:children).with(directory).and_return(['file'])
      allow(File).to receive(:identical?)
        .with(directory, File.join(@dir, 'mEDIA')).and_return(true)

      expect(described_class.case_insensitive_directory?(directory)).to be(false)
    end

    it 'does not mistake a distinct case-colliding sibling for case-insensitive' do
      volume = File.join(@dir, 'vol')
      first = File.join(volume, 'Media')
      second = File.join(volume, 'mEDIA')
      FileUtils.mkdir_p(first)
      FileUtils.mkdir_p(second)
      skip 'requires a case-sensitive filesystem' if File.identical?(first, second)

      expect(described_class.case_insensitive_directory?(first)).to be(false)
    end
  end

  describe '.multipage_tiff?' do
    def tiff_bytes(next_ifd)
      'II'.b + [42].pack('v') + [8].pack('V') + [0].pack('v') + [next_ifd].pack('V')
    end

    it 'detects multi-page and rejects single-page TIFFs' do
      multi = File.join(@dir, 'multi.tiff')
      single = File.join(@dir, 'single.tiff')
      File.binwrite(multi, tiff_bytes(14))
      File.binwrite(single, tiff_bytes(0))

      expect(described_class.multipage_tiff?(multi)).to be(true)
      expect(described_class.multipage_tiff?(single)).to be(false)
    end
  end

  describe '.target_blocked?' do
    it 'blocks only existing targets that cannot be replaced' do
      source = File.join(@dir, 'source.mkv')
      target = File.join(@dir, 'target.mp4')
      missing = File.join(@dir, 'missing.mp4')

      expect(described_class.target_blocked?(source, missing, false)).to be(false)
      File.write(source, 'source')
      File.write(target, 'target')
      expect(described_class.target_blocked?(source, target, false)).to be(false)
      expect(described_class.target_blocked?(source, target, true)).to be(false)
      File.delete(source)
      expect(described_class.target_blocked?(source, target, false)).to be(true)
    end
  end

  describe '.animated_png?' do
    it 'detects an acTL chunk before IDAT and rejects still PNGs' do
      png = "\x89PNG\r\n\x1a\n".b
      animated = File.join(@dir, 'animated.png')
      still = File.join(@dir, 'still.png')
      File.binwrite(animated, "#{png}#{png_chunk('IHDR', "\x00" * 13)}#{png_chunk('acTL')}#{png_chunk('IDAT')}")
      File.binwrite(still, "#{png}#{png_chunk('IHDR', "\x00" * 13)}#{png_chunk('IDAT')}")

      expect(described_class.animated_png?(animated)).to be(true)
      expect(described_class.animated_png?(still)).to be(false)
    end
  end
end
