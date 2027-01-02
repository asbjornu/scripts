# frozen_string_literal: true

require 'fileutils'
require 'timeout'

RSpec.describe MediaCompressor::Recovery do
  around do |example|
    Dir.mktmpdir('mc-recovery') do |root|
      @dir = root
      example.run
    end
  end

  it 'treats nil paths as absent' do
    expect(described_class.exists?(nil)).to be(false)
  end

  it 'detects hard-link support and reports unsupported directories without leaving probes' do
    expect { described_class.verify_directory_link_support(@dir) }.not_to raise_error
    expect(Dir.children(@dir)).to be_empty

    allow(File).to receive(:link).and_raise(Errno::EPERM, 'hard links unsupported')

    expect { described_class.verify_directory_link_support(@dir) }
      .to raise_error(MediaCompressor::CommandError, /hard links are not supported/)
    expect(Dir.children(@dir)).to be_empty
  end

  it 'tolerates volatile xattr ctime changes while fingerprinting' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    stat = File.stat(path)
    changed = false
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      next if changed

      File.utime(stat.atime, stat.mtime, path)
      changed = true
    end
    allow(digest).to receive(:hexdigest).and_return('hash')
    allow(MediaCompressor::FileMetadata).to receive(:volatile_xattrs)
      .with(path).and_return([], [['com.dropbox.attrs', 'changed']], [['com.dropbox.attrs', 'changed']])

    expect(described_class.fingerprint(path, preserve_atime: true)).to eq('hash')
  end

  it 'propagates volatile xattr read failures while fingerprinting' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    allow(MediaCompressor::FileMetadata).to receive(:volatile_xattrs)
      .with(path).and_raise(Errno::EIO, 'xattr read failed')

    expect { described_class.fingerprint(path, preserve_atime: true) }.to raise_error(Errno::EIO)
  end

  it 'tolerates volatile xattr changes before hashing begins' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    expected = Digest::SHA256.file(path).hexdigest
    stat = File.stat(path)
    changed = false
    allow(MediaCompressor::FileMetadata).to receive(:volatile_xattrs).with(path) do
      unless changed
        File.utime(stat.atime, stat.mtime, path)
        changed = true
      end
      [['com.dropbox.attrs', 'changed']]
    end

    expect(described_class.fingerprint(path, preserve_atime: true)).to eq(expected)
  end

  it 'rejects ctime-only changes not explained by volatile xattrs' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    stat = File.stat(path)
    changed = false
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      next if changed

      File.utime(stat.atime, stat.mtime, path)
      changed = true
    end
    allow(digest).to receive(:hexdigest).and_return('hash')
    allow(MediaCompressor::FileMetadata).to receive(:volatile_xattrs).with(path).and_return([])

    expect(described_class.fingerprint(path, preserve_atime: true)).to be_nil
  end

  it 'restores access time around fingerprinting when requested' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    expected = Digest::SHA256.file(path).hexdigest
    atime = Time.at(1_600_000_000)
    mtime = Time.at(1_600_001_000)
    File.utime(atime, mtime, path)

    expect(described_class.fingerprint(path, preserve_atime: true)).to eq(expected)
    expect(File.atime(path).to_i).to eq(atime.to_i)
    expect(File.mtime(path).to_i).to eq(mtime.to_i)
  end

  it 'does not restore timestamps onto a replacement path during hashing' do
    path = File.join(@dir, 'fingerprint')
    replacement = File.join(@dir, 'replacement')
    File.write(path, 'old')
    new_atime = Time.at(1_700_000_000)
    new_mtime = Time.at(1_800_000_000)
    File.write(replacement, 'new')
    File.utime(new_atime, new_mtime, replacement)
    digest = double('digest')
    swapped = false
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      next if swapped

      File.rename(replacement, path)
      swapped = true
    end
    allow(digest).to receive(:hexdigest).and_return('hash')

    expect(described_class.fingerprint(path, preserve_atime: true)).to be_nil
    stat = File.stat(path)
    expect(File.read(path)).to eq('new')
    expect(stat.atime.to_i).to eq(new_atime.to_i)
    expect(stat.mtime.to_i).to eq(new_mtime.to_i)
  end

  it 'does not overwrite newer timestamps after concurrent modification' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'old')
    old_mtime = Time.at(1_600_000_000)
    File.utime(old_mtime, old_mtime, path)
    digest = double('digest')
    modified = false
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      next if modified

      File.write(path, 'newer content')
      modified = true
    end
    allow(digest).to receive(:hexdigest).and_return('hash')

    expect(described_class.fingerprint(path, preserve_atime: true)).to be_nil
    expect(File.read(path)).to eq('newer content')
    expect(File.mtime(path).to_i).to be > old_mtime.to_i
  end

  it 'delivers interrupts while hashing under an object interrupt mask' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    started = Queue.new
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      started << true
      sleep 5
    end
    allow(digest).to receive(:hexdigest).and_return('hash')
    thread = Thread.new do
      Thread.handle_interrupt(Object => :never) do
        described_class.fingerprint(path, preserve_atime: true)
      rescue Interrupt
        :interrupted
      end
    end
    started.pop

    thread.raise(Interrupt)

    expect(Timeout.timeout(1) { thread.value }).to eq(:interrupted)
  ensure
    thread&.kill
    thread&.join
  end

  it 'keeps non-interruptible hashes protected from queued interrupts' do
    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    started = Queue.new
    release = Queue.new
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      started << true
      release.pop
    end
    allow(digest).to receive(:hexdigest).and_return('hash')
    thread = Thread.new do
      Thread.handle_interrupt(Object => :never) do
        MediaCompressor::Fingerprint.digest(path, preserve_atime: true, interruptible: false)
      end
    rescue Interrupt
      :interrupted
    end
    started.pop

    thread.raise(Interrupt)
    sleep 0.05
    expect(thread.alive?).to be(true)
    release << true

    expect(Timeout.timeout(1) { thread.value }).to eq(:interrupted)
  ensure
    release << true if release
    thread&.kill
    thread&.join
  end

  it 'restores access time when digesting is interrupted' do
    skip 'futimens unavailable' unless MediaCompressor::Fingerprint::FUTIMENS

    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    atime = Time.at(1_600_000_000)
    mtime = Time.at(1_600_001_000)
    File.utime(atime, mtime, path)
    started = Queue.new
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      started << true
      sleep 5
    end
    allow(MediaCompressor::Fingerprint::FUTIMENS).to receive(:call).and_return(0)
    thread = Thread.new do
      MediaCompressor::Fingerprint.digest(path, preserve_atime: true)
    rescue Interrupt
      :interrupted
    end
    started.pop

    thread.raise(Interrupt)

    expect(Timeout.timeout(1) { thread.value }).to eq(:interrupted)
    expect(MediaCompressor::Fingerprint::FUTIMENS).to have_received(:call)
    expect(File.stat(path).mtime.to_i).to eq(mtime.to_i)
  ensure
    thread&.kill
    thread&.join
  end

  it 'propagates futimens restoration failures' do
    skip 'futimens unavailable' unless MediaCompressor::Fingerprint::FUTIMENS

    path = File.join(@dir, 'fingerprint')
    File.write(path, 'content')
    allow(MediaCompressor::Fingerprint::FUTIMENS).to receive(:call).and_return(-1)
    allow(Fiddle).to receive(:last_error).and_return(Errno::EPERM::Errno)

    expect { MediaCompressor::Fingerprint.digest(path, preserve_atime: true) }
      .to raise_error(Errno::EPERM)
  end

  it 'does not restore access time after interrupted digest of a changed file' do
    skip 'futimens unavailable' unless MediaCompressor::Fingerprint::FUTIMENS

    path = File.join(@dir, 'fingerprint')
    File.write(path, 'old')
    started = Queue.new
    digest = double('digest')
    allow(Digest::SHA256).to receive(:new).and_return(digest)
    allow(digest).to receive(:update) do
      File.write(path, 'newer content')
      started << true
      sleep 5
    end
    allow(MediaCompressor::Fingerprint::FUTIMENS).to receive(:call).and_return(0)
    thread = Thread.new do
      MediaCompressor::Fingerprint.digest(path, preserve_atime: true)
    rescue Interrupt
      :interrupted
    end
    started.pop

    thread.raise(Interrupt)

    expect(Timeout.timeout(1) { thread.value }).to eq(:interrupted)
    expect(MediaCompressor::Fingerprint::FUTIMENS).not_to have_received(:call)
    expect(File.read(path)).to eq('newer content')
  ensure
    thread&.kill
    thread&.join
  end

  it 'clears inherited ACLs from private temporary directories on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?

    require 'etc'
    user = Etc.getpwuid(Process.uid).name
    parent = File.join(@dir, 'parent')
    Dir.mkdir(parent)
    expect(system('/bin/chmod', '+a', "user:#{user} allow read,file_inherit,directory_inherit", parent))
      .to be(true)
    child = File.join(parent, 'child')
    Dir.mkdir(child, 0o700)
    expect(MediaCompressor::MacAcl.acl(child)).not_to be_nil

    described_class.prepare_private_directory(child)

    expect(MediaCompressor::MacAcl.acl(child)).to be_nil
  end

  it 'requires temporary directories to be private' do
    directory = File.join(@dir, 'private')
    Dir.mkdir(directory, 0o700)
    expect { described_class.prepare_private_directory(directory) }.not_to raise_error
    File.chmod(0o755, directory)

    expect { described_class.prepare_private_directory(directory) }
      .to raise_error(MediaCompressor::CommandError, /not private/)
  end

  it 'restores a recovery file without clobbering existing or raced targets' do
    source = File.join(@dir, 'recovery')
    target = File.join(@dir, 'target')
    File.write(source, 'old')

    expect(described_class.restore(target, [source])).to be(true)
    expect(File.read(target)).to eq('old')
    expect(File.exist?(source)).to be(false)

    File.write(source, 'old')
    File.write(target, 'new')
    expect(described_class.restore(target, [source])).to be(false)
    expect(File.read(target)).to eq('new')
    expect(File.read(source)).to eq('old')

    File.delete(target)
    allow(File).to receive(:link).and_raise(Errno::EEXIST, 'target')
    expect(described_class.restore(target, [source])).to be(false)
    expect(File.read(source)).to eq('old')
  end

  it 'retains the recovery copy when the target is replaced after linking' do
    source = File.join(@dir, 'recovery')
    target = File.join(@dir, 'target')
    File.write(source, 'old')
    allow(File).to receive(:link).and_wrap_original do |method, from, to|
      result = method.call(from, to)
      File.delete(to)
      File.write(to, 'replacement')
      result
    end

    expect(described_class.restore(target, [source])).to be(false)
    expect(File.read(source)).to eq('old')
    expect(File.read(target)).to eq('replacement')
  end

  it 'retains the recovery copy and preserves a concurrent symlink at the target' do
    source = File.join(@dir, 'recovery')
    target = File.join(@dir, 'target')
    File.write(source, 'old')
    allow(File).to receive(:link).and_wrap_original do |method, from, to|
      result = method.call(from, to)
      File.delete(to)
      File.symlink(source, to)
      result
    end

    expect(described_class.restore(target, [source])).to be(false)
    expect(File.read(source)).to eq('old')
    expect(File.symlink?(target)).to be(true)
  end

  it 'ignores symlink recovery candidates' do
    original = File.join(@dir, 'original')
    real = File.join(@dir, 'real')
    link = File.join(@dir, 'recovery-link')
    target = File.join(@dir, 'target')
    File.write(original, 'original')
    File.write(real, 'real')
    File.symlink(original, link)

    expect(described_class.restore(target, [link])).to be(false)
    expect(File.exist?(target)).to be(false)
    expect(File.symlink?(link)).to be(true)

    expect(described_class.restore(target, [link, real])).to be(true)
    expect(File.read(target)).to eq('real')
    expect(File.exist?(real)).to be(false)
  end
end
