# frozen_string_literal: true

RSpec.describe MediaCompressor::FileMetadata do
  around do |example|
    Dir.mktmpdir('mc-metadata') do |dir|
      @dir = dir
      example.run
    end
  end

  def file(name)
    path = File.join(@dir, name)
    File.write(path, 'content')
    path
  end

  it 'restores permissions and modification time' do
    source = file('source.bin')
    target = file('target.bin')
    mtime = Time.at(1_600_000_000)
    File.chmod(0o640, source)
    File.utime(mtime, mtime, source)

    described_class.new(source).apply(target)

    expect(File.stat(target).mode & 0o777).to eq(0o640)
    expect(File.mtime(target).to_i).to eq(mtime.to_i)
  end

  it 'captures metadata only for selected media categories' do
    video = file('clip.mkv')
    raw = file('negative.cr2')
    compressed = file('photo.heic')
    audio = file('sound.wav')
    options = double('options', apply: true, only: [:video])

    captured = described_class.capture([video, raw, compressed, audio], options)

    expect(captured.keys).to eq([video])
    expect(described_class.capture([video], double('options', apply: false, only: [:video]))).to eq({})
  end

  it 'reports metadata capture progress' do
    video = file('clip.mkv')
    audio = file('sound.wav')
    options = double('options', apply: true, only: [:video])
    updates = []

    described_class.capture([video, audio], options) { |done, total| updates << [done, total] }

    expect(updates).to eq([[1, 2], [2, 2]])
  end

  it 'propagates extended attribute read failures from volatile snapshots' do
    source = file('source.bin')
    allow(MediaCompressor::MacMetadata).to receive(:xattrs).with(source).and_raise(Errno::EIO, 'read failed')

    expect { described_class.volatile_xattrs(source) }.to raise_error(Errno::EIO)
  end

  it 'restores attributes and timestamps before applying the final mode' do
    source = file('source.bin')
    target = file('target.bin')
    order = []
    allow(MediaCompressor::MacMetadata).to receive(:set_xattrs) { order << :xattrs }
    allow(File).to receive(:chmod).and_wrap_original do |method, *args|
      order << :chmod
      method.call(*args)
    end

    described_class.new(source).apply(target)

    expect(order).to eq(%i[xattrs chmod])
  end

  it 'raises when ACL restoration fails' do
    source = file('source.bin')
    target = file('target.bin')
    allow(MediaCompressor::MacAcl).to receive(:acl).and_return('acl-text')
    allow(MediaCompressor::MacAcl).to receive(:set_acl).and_raise(Errno::EPERM, 'acl failed')

    expect { described_class.new(source).apply(target) }.to raise_error(Errno::EPERM)
  end

  it 'restores ownership before applying mode bits' do
    source = file('source.bin')
    target = file('target.bin')
    order = []
    allow(File).to receive(:chown).and_wrap_original do |method, *args|
      order << :chown
      method.call(*args)
    end
    allow(File).to receive(:chmod).and_wrap_original do |method, *args|
      order << :chmod
      method.call(*args)
    end

    described_class.new(source).apply(target)

    expect(order.first(2)).to eq(%i[chown chmod])
  end

  it 'skips birth time when the platform does not support it' do
    source = file('source.bin')
    target = file('target.bin')
    now = Time.now
    stat = double('stat', size: 7, mode: 0o100644, atime: now, mtime: now, ctime: now, dev: 1, ino: 2, uid: Process.uid, gid: Process.gid)
    allow(stat).to receive(:birthtime).and_raise(NotImplementedError)
    allow(File).to receive(:stat).and_call_original
    allow(File).to receive(:stat).with(source).and_return(stat)

    expect(MediaCompressor::MacMetadata).not_to receive(:set_birthtime)
    described_class.new(source).apply(target)
  end

  it 'allows read-induced access-time changes and ctime-only metadata changes' do
    source = file('source.bin')
    metadata = described_class.new(source)
    stat = File.stat(source)
    File.utime(Time.now + 60, stat.mtime, source)
    expect(metadata.matches?(source)).to be(true)

    File.utime(stat.atime, stat.mtime, source)
    expect(metadata.matches?(source)).to be(true)
  end

  it 'detects changed permissions and modification times' do
    source = file('source.bin')
    metadata = described_class.new(source)
    File.chmod(0o600, source)

    expect(metadata.matches?(source)).to be(false)
    File.chmod(0o644, source)
    File.utime(Time.at(1_600_000_000), Time.at(1_600_000_000), source)
    expect(described_class.new(source).matches?(source)).to be(true)
  end

  it 'detects changed extended attributes on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    source = file('source.bin')
    metadata = described_class.new(source)
    MediaCompressor::MacMetadata.set_xattrs(source, [['com.example.mc-test', 'value']])

    expect(metadata.matches?(source)).to be(false)
  end

  it 'ignores macOS-managed access and provenance metadata added during conversion', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    source = file('source.bin')
    metadata = described_class.new(source)
    MediaCompressor::MacMetadata.set_xattrs(
      source,
      [['com.apple.macl', "\x00".b],
       ['com.apple.provenance', "\x01\x02".b],
       ['com.apple.lastuseddate#PS', "\x00".b * 16],
       ['com.dropbox.attrs', "\x0a\x12".b]]
    )

    expect(metadata.matches?(source)).to be(true)
  end

  it 'restores source and clears inherited access-control lists on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?
    require 'etc'

    source = file('source.bin')
    plain_source = file('plain.bin')
    target = file('target.bin')
    inherited = file('inherited.bin')
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read", source)).to be(true)
    expect(system('/bin/chmod', '+a', "user:#{user} allow read", inherited)).to be(true)

    described_class.new(source).apply(target)
    described_class.new(plain_source).apply(inherited)

    expect(MediaCompressor::MacAcl.acl(target)).to eq(MediaCompressor::MacAcl.acl(source))
    expect(MediaCompressor::MacAcl.acl(inherited)).to be_nil
  end

  it 'restores extended attributes and birth time on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    source = file('source.bin')
    target = file('target.bin')
    birthtime = Time.at(1_500_000_000)
    attributes = [['com.example.mc-test', "binary\x00value".b]]
    MediaCompressor::MacMetadata.set_birthtime(source, birthtime)
    MediaCompressor::MacMetadata.set_xattrs(source, attributes)

    described_class.new(source).apply(target)

    expect(File.birthtime(target).to_i).to eq(birthtime.to_i)
    expect(MediaCompressor::MacMetadata.xattrs(target).to_h)
      .to include('com.example.mc-test' => "binary\x00value".b)
  end
end
