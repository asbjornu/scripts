# frozen_string_literal: true

RSpec.describe MediaCompressor::SourceRollback do
  around do |example|
    Dir.mktmpdir('mc-source-rollback') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'keeps rollback incomplete while a staged original remains' do
    path = File.join(@dir, 'clip.mov')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'clip.mov')
    File.write(staging, 'original')
    File.write(path, 'recreated')
    state = { backup: nil, recovery: nil, staging: staging }

    expect(described_class.new(path, state).run).to be(false)
    expect(File.read(path)).to eq('recreated')
    expect(File.read(staging)).to eq('original')

    File.delete(path)

    expect(described_class.new(path, state).run).to be(true)
    expect(File.read(path)).to eq('original')
    expect(File.exist?(staging)).to be(false)
  end

  it 'restores from staging when the recovery path is a symlink to it' do
    path = File.join(@dir, 'clip.mov')
    staging_dir = File.join(@dir, '.mc-123-abcdef0123456789.stage')
    Dir.mkdir(staging_dir, 0o700)
    staging = File.join(staging_dir, 'clip.mov')
    File.write(staging, 'original')
    recovery = File.join(@dir, '.mc-123-abcdef0123456789.rec')
    File.symlink(staging, recovery)
    state = { backup: nil, recovery: recovery, staging: staging }

    expect(described_class.new(path, state).run).to be(true)
    expect(File.read(path)).to eq('original')
    expect(File.exist?(staging)).to be(false)
    expect(File.symlink?(recovery)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.stage'))).to be_empty
  end
end
