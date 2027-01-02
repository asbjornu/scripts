# frozen_string_literal: true

RSpec.describe MediaCompressor::TargetRollback do
  around do |example|
    Dir.mktmpdir('mc-target-rollback') do |dir|
      @dir = dir
      example.run
    end
  end

  def details_for(target, recovery, state)
    installed = File.exist?(target) ? MediaCompressor::SourceState.target_signature(target) : nil
    fingerprint = File.exist?(target) ? Digest::SHA256.file(target).hexdigest : nil
    {
      backup: nil, recovery: recovery, installed: installed,
      installed_fingerprint: fingerprint, state: state
    }
  end

  it 'runs rollback hashes with interrupts disabled' do
    target = File.join(@dir, 'target')
    recovery = File.join(@dir, 'recovery')
    File.write(target, 'installed')
    File.write(recovery, 'original')
    details = details_for(target, recovery, {})
    allow(MediaCompressor::Fingerprint).to receive(:matches?).and_call_original

    described_class.new(target, details).run

    expect(MediaCompressor::Fingerprint).to have_received(:matches?).with(
      target, details[:installed_fingerprint], preserve_atime: true, interruptible: false
    )
  end

  it 'restores a staged original when the recovery link is missing' do
    target = File.join(@dir, 'target')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'target')
    File.write(staging, 'original')
    details = details_for(target, File.join(@dir, 'missing-recovery'), staging: staging)

    expect(described_class.new(target, details).run).to be(true)

    expect(File.read(target)).to eq('original')
    expect(File.exist?(staging)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.stage'))).to be_empty
  end

  it 'retains a staged original when a conflicting target exists' do
    target = File.join(@dir, 'target')
    File.write(target, 'newer')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'target')
    File.write(staging, 'original')
    details = {
      backup: nil, recovery: File.join(@dir, 'missing-recovery'),
      installed: MediaCompressor::SourceState.target_signature(staging),
      installed_fingerprint: Digest::SHA256.file(staging).hexdigest,
      state: { staging: staging }
    }

    expect(described_class.new(target, details).run).to be(false)

    expect(File.read(target)).to eq('newer')
    expect(File.read(staging)).to eq('original')
  end

  it 'retains recovery when the target is a symlink to it' do
    target = File.join(@dir, 'target')
    recovery = File.join(@dir, 'recovery')
    File.write(recovery, 'original')
    File.symlink(recovery, target)
    details = {
      backup: nil, recovery: recovery, installed: nil,
      installed_fingerprint: nil, state: {}
    }

    described_class.new(target, details).run

    expect(File.symlink?(target)).to be(true)
    expect(File.read(recovery)).to eq('original')
  end

  it 'retains staging state until staged restoration succeeds' do
    target = File.join(@dir, 'target')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'target')
    File.write(staging, 'original')
    details = details_for(target, File.join(@dir, 'missing-recovery'), staging: staging)
    allow(MediaCompressor::Recovery).to receive(:restore).and_raise(Errno::EPERM, 'restore failed')

    expect { described_class.new(target, details).run }.to raise_error(Errno::EPERM)
    expect(details[:state][:staging]).to eq(staging)
    expect(File.read(staging)).to eq('original')
    allow(MediaCompressor::Recovery).to receive(:restore).and_call_original

    described_class.new(target, details).run

    expect(File.read(target)).to eq('original')
    expect(details[:state][:staging]).to be_nil
    expect(Dir.glob(File.join(@dir, '.mc-*.stage'))).to be_empty
  end

  it 'retains recovery when installed target verification is unstable' do
    target = File.join(@dir, 'target')
    recovery = File.join(@dir, 'recovery')
    File.write(target, 'installed')
    File.write(recovery, 'original')
    details = {
      backup: nil, recovery: recovery,
      installed: MediaCompressor::SourceState.target_signature(target),
      installed_fingerprint: Digest::SHA256.file(target).hexdigest,
      state: {}
    }
    allow(MediaCompressor::Fingerprint).to receive(:digest).and_return(nil)

    expect(described_class.new(target, details).run).to be(false)

    expect(File.read(target)).to eq('installed')
    expect(File.read(recovery)).to eq('original')
  end

  it 'restores from staging when the recovery path is a symlink to it' do
    target = File.join(@dir, 'target')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'target')
    File.write(staging, 'original')
    recovery = File.join(@dir, '.mc-123-abcdef0123456789.rec')
    File.symlink(staging, recovery)
    details = {
      backup: nil, recovery: recovery, installed: nil,
      installed_fingerprint: nil, state: { staging: staging }
    }

    expect(described_class.new(target, details).run).to be(true)
    expect(File.read(target)).to eq('original')
    expect(File.exist?(staging)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.stage'))).to be_empty
  end
end
