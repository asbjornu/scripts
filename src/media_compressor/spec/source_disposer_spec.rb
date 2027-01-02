# frozen_string_literal: true

require 'fileutils'

RSpec.describe MediaCompressor::SourceDisposer do
  around do |example|
    Dir.mktmpdir('mc-disposer') do |root|
      @root = root
      @dir = File.join(root, 'media')
      @trash_dir = File.join(root, 'trash')
      FileUtils.mkdir_p([@dir, @trash_dir])
      @source = File.join(@dir, 'clip.jpg')
      File.write(@source, 'data')
      example.run
    end
  end

  def move_to_trash(path)
    FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
  end

  it 'moves a validated source to Trash with its original path and name' do
    trash = double('trash')
    moved = []
    allow(trash).to receive(:move) do |path|
      moved << [path, File.read(path)]
      move_to_trash(path)
    end
    signature = MediaCompressor::SourceState.target_signature(@source)

    described_class.new(trash).dispose(@source, signature)

    expect(File.exist?(@source)).to be(false)
    expect(moved.length).to eq(1)
    expect(moved.first.first).to include('.mc-')
    expect(moved.first.first).not_to eq(@source)
    expect(File.basename(moved.first.first)).to eq('clip.jpg')
    expect(moved.first.last).to eq('data')
    expect(Dir.children(@trash_dir)).to eq(['clip.jpg'])
    expect(Dir.children(@dir)).to be_empty
  end

  it 'restores a source edited in place with unchanged metadata' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    fingerprint = MediaCompressor::Recovery.fingerprint(@source)
    stat = File.stat(@source)
    File.write(@source, 'new!')
    File.utime(stat.atime, stat.mtime, @source)
    trash = double('trash')
    expect(trash).not_to receive(:move)

    expect { described_class.new(trash).dispose(@source, signature, fingerprint) }
      .to raise_error(MediaCompressor::CommandError, /source changed/)
    expect(File.read(@source)).to eq('new!')
    expect(Dir.children(@dir)).to eq(['clip.jpg'])
  end

  it 'restores a newer source when its identity changed before disposal' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    File.write(@source, 'newer contents')
    trash = double('trash')
    expect(trash).not_to receive(:move)

    expect { described_class.new(trash).dispose(@source, signature) }
      .to raise_error(MediaCompressor::CommandError, /source changed/)
    expect(File.read(@source)).to eq('newer contents')
    expect(Dir.children(@dir)).to eq(['clip.jpg'])
  end

  it 'leaves the source in place when hard links are unsupported' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    allow(File).to receive(:link).and_raise(Errno::EPERM, 'hard links unsupported')
    trash = double('trash')

    expect { described_class.new(trash).dispose(@source, signature) }
      .to raise_error(MediaCompressor::CommandError, /hard link/)
    expect(File.read(@source)).to eq('data')
    expect(Dir.children(@dir)).to eq(['clip.jpg'])
  end

  it 'keeps a newer public source created while the staged original is trashed' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    fingerprint = MediaCompressor::Recovery.fingerprint(@source)
    trash = double('trash')
    allow(trash).to receive(:move) do |path|
      move_to_trash(path)
      File.write(@source, 'replacement')
    end

    described_class.new(trash).dispose(@source, signature, fingerprint)

    expect(File.read(@source)).to eq('replacement')
    expect(File.read(File.join(@trash_dir, 'clip.jpg'))).to eq('data')
    expect(Dir.children(@dir)).to eq(['clip.jpg'])
  end

  it 'does not trash a source replaced after preparation' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    fingerprint = MediaCompressor::Recovery.fingerprint(@source)
    trash = double('trash')
    expect(trash).not_to receive(:move)
    transaction = described_class.new(trash).prepare_dispose(@source, signature, fingerprint)
    replacement = File.join(@dir, 'replacement')
    File.write(replacement, 'replacement')
    File.rename(replacement, @source)

    expect { transaction.commit }
      .to raise_error(MediaCompressor::CommandError, /source changed/)
    expect(File.read(@source)).to eq('replacement')
  end

  it 'retains recovery when a recreated source is a symlink to it' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    fingerprint = MediaCompressor::Recovery.fingerprint(@source)
    trash = double('trash')
    transaction = described_class.new(trash).prepare_dispose(@source, signature, fingerprint)
    recovery = Dir.glob(File.join(@dir, '.mc-*rec*')).first
    File.delete(@source)
    File.symlink(recovery, @source)

    expect { transaction.commit }.to raise_error(MediaCompressor::CommandError, /source changed/)
    expect(File.symlink?(@source)).to be(true)
    expect(File.binread(recovery)).to eq('data')
  end

  it 'reports a source change instead of a nil recovery error when the source vanishes' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    File.delete(@source)
    trash = double('trash')

    expect { described_class.new(trash).dispose(@source, signature) }
      .to raise_error(MediaCompressor::CommandError, /source changed/)
  end

  it 'does not trash a replacement captured while staging the source' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    fingerprint = MediaCompressor::Recovery.fingerprint(@source)
    trash = double('trash')
    expect(trash).not_to receive(:move)
    transaction = described_class.new(trash).prepare_dispose(@source, signature, fingerprint)
    allow(MediaCompressor::Recovery).to receive(:staging_path).and_wrap_original do |method, path|
      staging = method.call(path)
      replacement = File.join(@dir, 'replacement')
      File.write(replacement, 'replacement')
      File.rename(replacement, path)
      staging
    end

    expect { transaction.commit }.to raise_error(MediaCompressor::CommandError, /source changed/)
    expect(File.read(@source)).to eq('replacement')
    recovered = Dir.glob(File.join(@dir, '.mc-*')).find { |path| File.file?(path) }
    expect(File.binread(recovered)).to eq('data')
    expect(Dir.glob(File.join(@dir, '.mc-*.stage'))).to be_empty
  end

  it 'does not overwrite a recreated source during rollback' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    trash = double('trash')
    allow(trash).to receive(:move) do |path|
      move_to_trash(path)
      File.write(@source, 'recreated')
      raise Interrupt
    end

    expect { described_class.new(trash).dispose(@source, signature) }
      .to raise_error(Interrupt)
    expect(File.read(@source)).to eq('recreated')
    recovered = Dir.glob(File.join(@dir, '.mc-*')).find { |path| File.file?(path) }
    expect(File.binread(recovered)).to eq('data')
  end

  it 'restores the source when interrupted after Trash moves it' do
    signature = MediaCompressor::SourceState.target_signature(@source)
    trash = double('trash')
    allow(trash).to receive(:move) do |path|
      move_to_trash(path)
      raise Interrupt
    end

    expect { described_class.new(trash).dispose(@source, signature) }
      .to raise_error(Interrupt)
    expect(File.read(@source)).to eq('data')
    expect(Dir.children(@dir)).to eq(['clip.jpg'])
  end
end
