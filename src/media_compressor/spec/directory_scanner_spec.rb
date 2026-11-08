# frozen_string_literal: true

require 'fileutils'
require 'timeout'

RSpec.describe MediaCompressor::DirectoryScanner do
  around do |example|
    Dir.mktmpdir('mc-scanner') do |dir|
      @root = dir
      @dir = File.join(dir, 'media')
      FileUtils.mkdir_p(@dir)
      example.run
    end
  end

  def create(relative, content = 'x')
    path = File.join(@dir, relative)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  it 'returns every file recursively in sorted order' do
    top = create('a.txt')
    nested = create('nested/b.txt')
    hidden = create('nested/.hidden')
    deep = create('nested/deeper/c.jpg')

    expect(described_class.scan(@dir)).to eq([top, nested, hidden, deep].sort)
  end

  it 'does not follow a directory replaced by a symlink during enumeration' do
    visible = create('visible.jpg')
    outside = File.join(@root, 'outside')
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, 'secret.jpg'), 'secret')
    nested = File.join(@dir, 'nested')
    FileUtils.mkdir_p(nested)
    swapped = false
    allow(Dir).to receive(:open).and_wrap_original do |method, path|
      dir = method.call(path)
      if path == nested && !swapped
        swapped = true
        File.rename(nested, "#{nested}-moved")
        File.symlink(outside, nested)
      end
      dir
    end

    expect(described_class.scan(@dir)).to eq([visible])
  end

  it 'records ancestry that becomes invalid when a parent directory is replaced' do
    nested = File.join(@dir, 'nested')
    FileUtils.mkdir_p(nested)
    original = File.join(nested, 'original.jpg')
    File.write(original, 'original')
    outside = File.join(@root, 'outside')
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, 'original.jpg'), 'outside')
    result = described_class.scan(@dir)
    File.rename(nested, "#{nested}-moved")
    File.symlink(outside, nested)

    expect(result).to eq([original])
    expect(result.ancestry[original].valid_for?(original)).to be(false)
  end

  it 'does not follow directory symlinks or accept a symlinked root' do
    outside = File.join(@root, 'outside')
    FileUtils.mkdir_p(outside)
    secret = File.join(outside, 'secret.jpg')
    File.write(secret, 'secret')
    link = File.join(@dir, 'link')
    File.symlink(outside, link)
    root_link = File.join(@root, 'root-link')
    File.symlink(outside, root_link)

    results = described_class.scan(@dir)

    expect(results).to include(link)
    expect(results).not_to include(secret)
    expect { described_class.scan(root_link) }
      .to raise_error(ArgumentError, /symbolic link/)
  end

  it 'excludes generated temporary and recovery names' do
    visible = create('.hidden-user')
    created = create('.mc-notes.txt')
    File.write(File.join(@dir, '.mc-123-abcdef0123456789.tmp'), 'partial')
    File.write(File.join(@dir, '.mc-123-abcdef0123456789.src.mkv'), 'original')
    File.write(File.join(@dir, '.mc-report-123-abcdef0123456789.tmp'), 'report')
    temp_dir = File.join(@dir, '.mc-456-abcdef0123456789.tmp')
    FileUtils.mkdir_p(temp_dir)
    File.write(File.join(temp_dir, 'output.mkv'), 'partial')

    expect(described_class.scan(@dir)).to eq([created, visible].sort)
  end

  it 'prunes Photos libraries without reading their contents' do
    skip 'cannot simulate unreadable directories as root' if Process.uid.zero?

    visible = create('visible.jpg')
    originals = File.join(@dir, 'Library.photoslibrary', 'originals')
    FileUtils.mkdir_p(originals)
    File.write(File.join(originals, 'secret.jpg'), 'secret')
    File.chmod(0o000, originals)

    expect(described_class.scan(@dir)).to eq([visible])
  ensure
    File.chmod(0o755, originals) if originals
  end

  it 'prunes configured Photos libraries without reading their contents' do
    skip 'cannot simulate unreadable directories as root' if Process.uid.zero?

    visible = create('visible.jpg')
    library = File.join(@dir, 'private-library')
    locked = File.join(library, 'originals')
    FileUtils.mkdir_p(locked)
    File.write(File.join(locked, 'secret.jpg'), 'secret')
    File.chmod(0o000, locked)

    expect(described_class.scan(@dir, photos_libraries: [library])).to eq([visible])
  ensure
    File.chmod(0o755, locked) if locked
  end

  it 'prunes macOS package directories' do
    visible = create('visible.caf')
    create('Ideas.band/Media/Audio Files/take.caf')
    create('Song.logicx/Media/take.caf')
    create('Movie.rcproject/Proxies/clip.mp4')
    create('TV/Media.localized/Home Videos/clip.mp4')

    expect(described_class.scan(@dir)).to eq([visible])
  end

  it 'excludes configured files and directories' do
    visible = create('visible.jpg')
    ignored_dir = File.join(@dir, 'ignored')
    create('ignored/clip.jpg')
    ignored_file = create('skip.jpg')

    expect(described_class.scan(@dir, excluded_paths: [ignored_dir, ignored_file])).to eq([visible])
  end

  it 'returns an empty list for an empty directory and reports scan progress' do
    expect(described_class.scan(@dir)).to eq([])
    create('a.jpg')
    create('nested/b.jpg')
    updates = []

    described_class.scan(@dir) { |files, directories| updates << [files, directories] }

    expect(updates.first).to eq([0, 1])
    expect(updates.last).to eq([2, 2])
  end

  it 'ignores Trash and unreadable directories' do
    skip 'cannot simulate unreadable directories as root' if Process.uid.zero?

    visible = create('visible.jpg')
    trash = File.join(@dir, '.Trash')
    locked = File.join(@dir, 'locked')
    [trash, locked].each { |directory| FileUtils.mkdir_p(directory) }
    File.write(File.join(trash, 'deleted.jpg'), 'deleted')
    File.write(File.join(locked, 'secret.txt'), 'secret')
    File.chmod(0o000, trash)
    File.chmod(0o000, locked)

    expect(described_class.scan(@dir)).to eq([visible])
  ensure
    File.chmod(0o755, trash) if trash
    File.chmod(0o755, locked) if locked
  end

  it 'skips entries that vanish or become inaccessible during traversal' do
    first = create('a.jpg')
    create('b.jpg')
    nested = File.join(@dir, 'nested')
    FileUtils.mkdir_p(nested)
    allow(MediaCompressor::DirectoryAccess).to receive(:lstat_child).and_call_original
    allow(MediaCompressor::DirectoryAccess).to receive(:lstat_child)
      .with(kind_of(Integer), 'b.jpg').and_return(nil)
    allow(Dir).to receive(:open).and_call_original
    allow(Dir).to receive(:open).with(nested).and_raise(Errno::ENOTDIR)

    expect(described_class.scan(@dir)).to eq([first])
  end

  it 'skips named pipes without blocking' do
    visible = create('visible.jpg')
    File.mkfifo(File.join(@dir, 'pipe.wav'))

    expect(Timeout.timeout(2) { described_class.scan(@dir) }).to eq([visible])
  end

  it 'raises for a missing directory' do
    expect { described_class.scan(File.join(@root, 'missing')) }
      .to raise_error(ArgumentError, /Directory not found/)
  end
end
