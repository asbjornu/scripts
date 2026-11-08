# frozen_string_literal: true

require 'fileutils'

require 'shellwords'

RSpec.describe MediaCompressor::Converter do
  def default_options(overrides = {})
    MediaCompressor::Options.new({
      apply: true,
      keep_originals: false,
      reencode: false,
      only: [:video],
      video_codec: 'hevc',
      crf: nil,
      preset: 'medium',
      image_quality: 85,
      audio_bitrate: '192k',
      flac_level: 8,
      photos_libraries: [],
      verbose: false,
      limit: nil
    }.merge(overrides))
  end

  def plan(overrides = {})
    MediaCompressor::Plan.new({
      source: @source,
      target: @target,
      category: :video,
      kind: :video_remux,
      source_size: 100,
      note: 'h264/aac -> h264/aac',
      in_place: false
    }.merge(overrides))
  end

  around do |example|
    Dir.mktmpdir('mc-converter') do |dir|
      @dir = dir
      @source = File.join(dir, 'clip.mkv')
      @target = File.join(dir, 'clip.mp4')
      @args_file = File.join(dir, 'args')
      File.write(@source, 'x' * 100)
      example.run
    end
  end

  def executable(name, body)
    path = File.join(@dir, name)
    write_executable(path, "#!/usr/bin/env bash\n#{body}")
    path
  end

  def fake_ffprobe
    json = '{"streams":[{"codec_type":"video","codec_name":"h264","disposition":{"attached_pic":0},"duration":"10.0"},' \
           '{"codec_type":"audio","codec_name":"aac","sample_rate":"48000","channels":2,"duration":"10.0"}],' \
           '"format":{"duration":"10.0"}}'
    executable('ffprobe', "cat <<'JSON'\n#{json}\nJSON\n")
  end

  def fake_ffmpeg(size: 10, fail: false, source_change: nil)
    body = if fail
             "for last; do :; done\nhead -c 10 /dev/zero > \"$last\"\necho 'encode failed' >&2\nexit 1\n"
           else
             "#{source_change_script(source_change)}for last; do :; done\n" \
               "head -c #{size} /dev/zero > \"$last\"\n"
           end
    executable('ffmpeg', body)
  end

  def source_change_script(change)
    source = Shellwords.escape(@source)
    case change
    when :append
      "printf 'changed' >> #{source}\n"
    when :replace
      replacement = Shellwords.escape("#{@source}.replacement")
      "printf 'newer' > #{replacement}\nmv #{replacement} #{source}\n"
    else
      ''
    end
  end

  def fake_exiftool(fail: false)
    executable('exiftool', fail ? "echo 'exif failed' >&2\nexit 1\n" : "exit 0\n")
  end

  before do
    @trash_dir = File.join(@dir, 'trash')
    FileUtils.mkdir_p(@trash_dir)
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end
  end

  def converter(ffmpeg: fake_ffmpeg, exiftool: fake_exiftool, probe: nil, options: default_options)
    probe ||= MediaCompressor::Probe.new(fake_ffprobe, nil)
    paths = { ffmpeg: ffmpeg, sips: nil, exiftool: exiftool }
    described_class.new(options, probe, paths, log: nil)
  end

  it 'replaces the original after a smaller, verified conversion' do
    File.chmod(0o640, @source)
    atime = Time.at(1_500_000_000)
    mtime = Time.at(1_600_000_000)
    File.utime(atime, mtime, @source)

    result = converter.convert(plan)

    expect(result.status).to eq(:converted)
    expect(result.source_size).to eq(100)
    expect(result.target_size).to eq(10)
    expect(File.exist?(@source)).to be(false)
    expect(Dir.children(@trash_dir)).to include('clip.mkv')
    expect(File.size(@target)).to eq(10)
    expect(File.stat(@target).mode & 0o777).to eq(0o640)
    expect(File.atime(@target).to_i).to eq(atime.to_i)
    expect(File.mtime(@target).to_i).to eq(mtime.to_i)
  end

  it 'replaces an existing target when the original source still exists' do
    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))

    result = converter.convert(planned)

    expect(result.status).to eq(:converted)
    expect(File.exist?(@source)).to be(false)
    expect(File.size(@target)).to eq(10)
    expect(File.read(@target)).not_to eq('old target')
    expect(Dir.children(@trash_dir)).to include('clip.mkv', 'clip.mp4')
  end

  it 'restores the previous target when source disposal fails' do
    File.write(@target, 'previous target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    allow_any_instance_of(MediaCompressor::SourceDisposer)
      .to receive(:prepare_dispose).and_raise(MediaCompressor::CommandError, 'source changed during conversion')

    result = converter(options: default_options(reencode: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(File.read(@target)).to eq('previous target')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'rolls back when the target disappears during source disposal commit' do
    target_converter = converter
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      File.delete(@target) if File.basename(path) == File.basename(@source)
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'rejects a source replaced while capturing the baseline' do
    planned = plan(source_signature: MediaCompressor::SourceState.signature(@source))
    snapshot = MediaCompressor::SourceSnapshot.new(planned, default_options)
    allow(MediaCompressor::SourceSnapshot).to receive(:new).and_return(snapshot)
    allow(snapshot).to receive(:capture).and_wrap_original do |method|
      captured = method.call
      File.write(@source, 'newer source contents')
      captured
    end

    result = converter(ffmpeg: fake_ffmpeg(fail: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed since planning')
    expect(File.read(@source)).to eq('newer source contents')
    expect(File.exist?(@target)).to be(false)
  end

  it 'rolls back when the source recovery link changes before cleanup' do
    target_converter = converter
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      recovery = Dir.glob(File.join(@dir, '.mc-*rec*')).first
      File.write(recovery, 'changed source') if File.basename(path) == File.basename(@source) && recovery
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.binread(@source)).to eq('changed source')
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'attempts target rollback when source rollback fails' do
    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      File.delete(@target) if File.basename(path) == File.basename(@source)
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end
    allow_any_instance_of(MediaCompressor::SourceRollback).to receive(:run)
      .and_raise(Errno::EPERM, 'source rollback failed')

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source rollback failed')
    expect(File.read(@target)).to eq('old target')
  end

  it 'rolls back an existing target when the replacement changes before Trash' do
    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    disposer = target_converter.instance_variable_get(:@disposer)
    allow(disposer).to receive(:prepare_dispose).and_wrap_original do |method, *args|
      transaction = method.call(*args)
      recovery = Dir.glob(File.join(@dir, '.mc-*rec*')).find { |path| File.binread(path) == 'old target' }
      File.write(recovery, 'changed original')
      transaction
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('changed original')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
  end

  it 'rolls back when a displaced target changes during source disposal' do
    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      if File.basename(path) == File.basename(@source)
        recovery = Dir.glob(File.join(@dir, '.mc-*rec*')).find { |candidate| File.binread(candidate) == 'old target' }
        File.write(recovery, 'changed original') if recovery
      end
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('changed original')
    expect(File.binread(@source)).to eq('x' * 100)
  end

  it 'does not clobber a target created while replacing an existing target' do
    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    replaced = false
    allow(File).to receive(:rename).and_wrap_original do |method, source, destination|
      result = method.call(source, destination)
      if !replaced && source == @target && File.basename(destination).include?('.swap')
        File.write(@target, 'newer target')
        replaced = true
      end
      result
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('could not replace target')
    expect(File.read(@target)).to eq('newer target')
    expect(File.binread(@source)).to eq('x' * 100)
    recovered = Dir.glob(File.join(@dir, '.mc-*rec*'))
                   .find { |path| File.binread(path) == 'old target' }
    expect(recovered).not_to be_nil
  end

  it 'rolls back when a newly installed target disappears before source disposal commits' do
    target_converter = converter
    disposer = target_converter.instance_variable_get(:@disposer)
    allow(disposer).to receive(:prepare_dispose).and_wrap_original do |method, *args|
      transaction = method.call(*args)
      File.delete(@target)
      transaction
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.children(@trash_dir)).to be_empty
  end

  it 'preserves access time while validating an in-place replacement' do
    atime = Time.at(1_500_000_000)
    mtime = Time.at(1_600_000_000)
    File.utime(atime, mtime, @source)
    planned = plan(target: @source, in_place: true,
                   target_signature: MediaCompressor::SourceState.target_signature(@source))

    result = converter.convert(planned)

    expect(result.status).to eq(:converted)
    expect(File.atime(@source).to_i).to eq(atime.to_i)
    expect(File.mtime(@source).to_i).to eq(mtime.to_i)
  end

  it 'restores the previous target when disposing of the source fails' do
    File.write(@target, 'previous target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      raise MediaCompressor::CommandError, 'trash source failed' if File.basename(path) == File.basename(@source)

      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('trash source failed')
    expect(File.read(@target)).to eq('previous target')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'rolls back the target when cancelled after installation' do
    target_converter = converter
    installer = target_converter.instance_variable_get(:@installer)
    allow(installer).to receive(:prepare_install).and_wrap_original do |method, planned, temp|
      transaction = method.call(planned, temp)
      target_converter.request_cancel
      transaction
    end

    expect { target_converter.convert(plan) }.to raise_error(Interrupt)
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'creates temporary encodings in a private directory on the same filesystem' do
    target_converter = converter
    encoder = target_converter.instance_variable_get(:@encoder)
    observed = {}
    allow(encoder).to receive(:encode) do |_plan, temp, _progress|
      observed[:mode] = File.stat(File.dirname(temp)).mode & 0o777
      observed[:dir] = File.dirname(File.dirname(temp))
      File.binwrite(temp, 'partial')
      raise MediaCompressor::CommandError, 'ffmpeg failed'
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(observed).to eq(mode: 0o700, dir: @dir)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'leaves the original untouched when ownership cannot be restored' do
    allow(File).to receive(:chown).and_raise(Errno::EPERM, 'chown failed')

    result = converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('Operation not permitted')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'captures source metadata before reading content for the fingerprint' do
    order = []
    allow(MediaCompressor::FileMetadata).to receive(:new).and_wrap_original do |method, path|
      order << :metadata
      method.call(path)
    end
    allow(MediaCompressor::Recovery).to receive(:fingerprint).and_wrap_original do |method, path, *args, **kwargs|
      order << :fingerprint
      method.call(path, *args, **kwargs)
    end

    converter.convert(plan)

    expect(order.index(:metadata)).to be < order.index(:fingerprint)
  end

  it 'does not fingerprint sources that will not be disposed of' do
    calls = []
    allow(MediaCompressor::Recovery).to receive(:fingerprint).and_wrap_original do |method, path, *args, **kwargs|
      calls << path if path == @source
      method.call(path, *args, **kwargs)
    end

    result = converter(options: default_options(keep_originals: true)).convert(plan)
    expect(result.status).to eq(:converted)
    expect(calls).to be_empty

    planned = plan(
      target: @source, in_place: true,
      target_signature: MediaCompressor::SourceState.target_signature(@source),
      target_fingerprint: Digest::SHA256.hexdigest('x' * 100)
    )
    target_converter = converter
    encoder = target_converter.instance_variable_get(:@encoder)
    source_calls_before_encode = nil
    allow(encoder).to receive(:encode).and_wrap_original do |method, *args|
      source_calls_before_encode = calls.dup
      method.call(*args)
    end

    result = target_converter.convert(planned)
    expect(result.status).to eq(:converted)
    expect(source_calls_before_encode).to be_empty
  end

  it 'rolls back when interrupted while verifying the installed target' do
    target_converter = converter
    source_moved = false
    interrupted = false
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
      source_moved = true if File.basename(path) == File.basename(@source)
    end
    allow(MediaCompressor::Fingerprint).to receive(:digest).and_wrap_original do |method, path, **kwargs|
      if source_moved && !interrupted && path == @target
        interrupted = true
        raise Interrupt
      end
      method.call(path, **kwargs)
    end

    expect { target_converter.convert(plan) }.to raise_error(Interrupt)
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'fails when installed output metadata changes during source disposal on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    target_converter = converter
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      MediaCompressor::MacMetadata.set_xattrs(@target, [['com.example.mc-test', 'changed']]) if
        File.basename(path) == File.basename(@source)
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.binread(@source)).to eq('x' * 100)
  end

  it 'allows Dropbox sync metadata to change on the installed target', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    target_converter = converter
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      MediaCompressor::MacMetadata.set_xattrs(@target, [['com.dropbox.attrs', "\x0a\x12".b]]) if
        File.basename(path) == File.basename(@source)
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(plan)

    expect(result.status).to eq(:converted)
    expect(File.exist?(@source)).to be(false)
    expect(File.exist?(@target)).to be(true)
  end

  it 'fails when replacement output metadata changes during source disposal on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      MediaCompressor::MacMetadata.set_xattrs(@target, [['com.example.mc-test', 'changed']]) if
        File.basename(path) == File.basename(@source)
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.binread(@source)).to eq('x' * 100)
  end

  it 'ignores read-induced atime changes for in-place and replaced targets' do
    planned = plan(
      target: @source, in_place: true,
      target_signature: MediaCompressor::SourceState.target_signature(@source),
      target_metadata: MediaCompressor::FileMetadata.new(@source)
    )
    stat = File.stat(@source)
    File.utime(Time.now + 60, stat.mtime, @source)

    result = converter.convert(planned)
    expect(result.status).to eq(:converted)

    File.binwrite(@source, 'x' * 100)
    File.write(@target, 'old target')
    planned = plan(
      target_signature: MediaCompressor::SourceState.target_signature(@target),
      target_metadata: MediaCompressor::FileMetadata.new(@target)
    )
    stat = File.stat(@target)
    File.utime(Time.now + 60, stat.mtime, @target)

    result = converter.convert(planned)
    expect(result.status).to eq(:converted)
    expect(File.exist?(@source)).to be(false)
    expect(File.size(@target)).to eq(10)
  end

  it 'keeps the audio source when verification fails' do
    source_info = {
      audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100,
      channels: 2, channel_layout: 'stereo', duration: 10.0,
      audio_durations: [10.0], audio_bit_depths: [16]
    }
    output_info = source_info.merge(audio_codecs: %w[flac], sample_rate: 48_000)
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:audio) do |path|
      path == @source ? source_info : output_info
    end
    planned = plan(
      target: File.join(@dir, 'clip.flac'), category: :audio, kind: :audio,
      note: 'pcm_s16le -> FLAC'
    )

    result = converter(probe: probe, options: default_options(only: [:audio])).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('sample rate')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(File.exist?(planned.target)).to be(false)
  end

  it 'fails when source metadata changes during target installation on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    allow_any_instance_of(MediaCompressor::TargetInstaller).to receive(:prepare_install)
      .and_wrap_original do |method, planned, temp|
      MediaCompressor::MacMetadata.set_xattrs(@source, [['com.example.mc-test', 'changed']])
      method.call(planned, temp)
    end

    result = converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.exist?(@target)).to be(false)
    expect(File.exist?(@source)).to be(true)
  end

  it 'rolls back when target metadata changes during source disposal on macOS', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      if File.basename(path) == File.basename(@source)
        recovery = Dir.glob(File.join(@dir, '.mc-*rec*'))
                      .find { |candidate| File.binread(candidate) == 'old target' }
        MediaCompressor::MacMetadata.set_xattrs(recovery, [['com.example.mc-test', 'changed']])
      end
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('old target')
    expect(MediaCompressor::MacMetadata.xattrs(@target).to_h).to include('com.example.mc-test' => 'changed')
  end

  it 'keeps the original when --keep-originals is given' do
    result = converter(options: default_options(keep_originals: true)).convert(plan)

    expect(result.status).to eq(:converted)
    expect(File.exist?(@source)).to be(true)
    expect(File.exist?(@target)).to be(true)
  end

  it 'completes replacing an existing target when the Trash adds access metadata', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    File.write(@target, 'old target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    target_converter = converter(options: default_options(reencode: true))
    moved_paths = []
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      moved_paths << path
      MediaCompressor::MacMetadata.set_xattrs(path, [['com.apple.macl', "\x00".b]])
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
    end

    result = target_converter.convert(planned)

    expect(result.status).to eq(:converted)
    expect(File.exist?(@source)).to be(false)
    expect(File.read(@target)).not_to eq('old target')
    expect(moved_paths).not_to include(@target, @source)
    expect(moved_paths).to all(include('.mc-'))
    expect(Dir.children(@trash_dir)).to include('clip.mkv', 'clip.mp4')
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'skips the conversion when the output is not smaller' do
    result = converter(ffmpeg: fake_ffmpeg(size: 200)).convert(plan)

    expect(result.status).to eq(:skipped)
    expect(result.message).to eq('output is not smaller; original kept')
    expect(File.exist?(@source)).to be(true)
    expect(File.exist?(@target)).to be(false)
  end

  it 'reports failures and removes temporary files when encoding or metadata cleanup fails' do
    [[-> { converter(ffmpeg: fake_ffmpeg(fail: true)) }, 'ffmpeg failed'],
     [-> { converter(exiftool: fake_exiftool(fail: true)) }, 'exiftool failed']].each do |build, message|
      result = build.call.convert(plan)

      expect(result.status).to eq(:failed)
      expect(result.message).to include(message)
      expect(File.exist?(@source)).to be(true)
      expect(File.exist?(@target)).to be(false)
    end
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'refuses to overwrite a pre-existing or racing target created during conversion' do
    [false, true].each do |reencode|
      File.write(@target, 'existing')
      result = converter(options: default_options(reencode: reencode)).convert(plan)

      expect(result.status).to eq(:failed)
      expect(result.message).to include('target appeared during conversion')
      expect(File.read(@target)).to eq('existing')
      expect(File.exist?(@source)).to be(true)
      File.delete(@target)
    end

    allow(File).to receive(:link).and_wrap_original do |method, source, target|
      File.write(target, 'appeared') if target == @target
      method.call(source, target)
    end
    result = converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target appeared during conversion')
    expect(File.read(@target)).to eq('appeared')
    expect(File.exist?(@source)).to be(true)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'leaves an existing target untouched when metadata restoration fails' do
    File.write(@target, 'existing')
    allow(MediaCompressor::MacMetadata)
      .to receive(:set_xattrs).and_raise(Errno::EPERM, 'setxattr failed')

    result = converter(options: default_options(reencode: true)).convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('Operation not permitted')
    expect(File.read(@target)).to eq('existing')
    expect(File.exist?(@source)).to be(true)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'allows source ctime changes explained by volatile xattrs after planning' do
    metadata = MediaCompressor::FileMetadata.new(@source)
    planned = plan(
      source_signature: MediaCompressor::SourceState.signature(@source),
      source_metadata: metadata
    )
    stat = File.stat(@source)
    File.utime(stat.atime, stat.mtime, @source)
    allow(metadata).to receive(:volatile_xattrs_changed?).with(@source).and_return(true)

    result = converter.convert(planned)

    expect(result.status).to eq(:converted)
  end

  it 'refuses to finalize when the source is modified during encoding' do
    result = converter(ffmpeg: fake_ffmpeg(source_change: :append)).convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.read(@source)).to eq("#{'x' * 100}changed")
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'refuses to replace an in-place source that changed during encoding' do
    result = converter(ffmpeg: fake_ffmpeg(source_change: :replace))
             .convert(plan(target: @source, in_place: true))

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.read(@source)).to eq('newer')
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'refuses to convert when the source changed since planning' do
    planned = plan(source_signature: MediaCompressor::SourceState.signature(@source))
    File.write(@source, 'newer source contents')

    result = converter(ffmpeg: fake_ffmpeg(fail: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed since planning')
    expect(File.read(@source)).to eq('newer source contents')
    expect(File.exist?(@target)).to be(false)
  end

  it 'does not finalize after cancellation' do
    target_converter = converter
    encoder = target_converter.instance_variable_get(:@encoder)
    verifier = target_converter.instance_variable_get(:@verifier)
    allow(encoder).to receive(:encode) { |_plan, temp, _progress| File.binwrite(temp, 'x' * 10) }
    allow(verifier).to receive(:verify) { target_converter.request_cancel }

    expect { target_converter.convert(plan) }.to raise_error(Interrupt)
    expect(File.exist?(@source)).to be(true)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'replaces an existing target when --reencode is given' do
    File.write(@target, 'existing')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))

    result = converter(options: default_options(reencode: true)).convert(planned)

    expect(result.status).to eq(:converted)
    expect(File.size(@target)).to eq(10)
    expect(File.exist?(@source)).to be(false)
    expect(Dir.children(@trash_dir)).to contain_exactly('clip.mkv', 'clip.mp4')
  end

  it 'moves an in-place original to Trash before installing the replacement' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))

    result = converter.convert(planned)

    expect(result.status).to eq(:converted)
    expect(File.size(@source)).to eq(10)
    expect(Dir.children(@trash_dir)).to include('clip.mkv')
  end

  it 'restores an in-place original when installation fails' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    allow(File).to receive(:link).and_wrap_original do |method, source, target|
      raise Errno::EEXIST, 'exists' if source.include?('.tmp')

      method.call(source, target)
    end

    result = converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target appeared during conversion')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
  end

  it 'fails without moving an in-place source when hard links are unsupported' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    allow(File).to receive(:link).and_raise(Errno::EPERM, 'hard links unsupported')

    result = converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('hard link')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'preserves newer target contents that keep the same size and mtime' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    target_converter = converter
    installer = target_converter.instance_variable_get(:@installer)
    allow(installer).to receive(:prepare_install).and_wrap_original do |method, target_plan, temp|
      transaction = method.call(target_plan, temp)
      stat = File.stat(@source)
      File.binwrite(@source, 'y' * 10)
      File.utime(stat.atime, stat.mtime, @source)
      target_converter.request_cancel
      transaction
    end

    expect { target_converter.convert(planned) }.to raise_error(Interrupt)
    expect(File.binread(@source)).to eq('y' * 10)
    expect(Dir.glob(File.join(@dir, '.mc-*')).any? { |path| File.binread(path) == 'x' * 100 }).to be(true)
  end

  it 'preserves a newer target when rolling back an interrupted replacement' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    target_converter = converter
    installer = target_converter.instance_variable_get(:@installer)
    allow(installer).to receive(:prepare_install).and_wrap_original do |method, target_plan, temp|
      transaction = method.call(target_plan, temp)
      File.write(@source, 'newer contents')
      target_converter.request_cancel
      transaction
    end

    expect { target_converter.convert(planned) }.to raise_error(Interrupt)
    expect(File.read(@source)).to eq('newer contents')
    expect(Dir.glob(File.join(@dir, '.mc-*')).any? { |path| File.binread(path) == 'x' * 100 }).to be(true)
  end

  it 'restores an in-place original when interrupted after Trash moves its backup' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    allow_any_instance_of(MediaCompressor::Trash).to receive(:move) do |_trash, path|
      FileUtils.mv(path, File.join(@trash_dir, File.basename(path)))
      raise Interrupt
    end

    expect { converter.convert(planned) }.to raise_error(Interrupt)
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end

  it 'restores an in-place original when interrupted during installation' do
    planned = plan(target: @source, in_place: true, target_signature: MediaCompressor::SourceState.target_signature(@source))
    allow(File).to receive(:link).and_wrap_original do |method, source, target|
      raise Interrupt if source.include?('.tmp')

      method.call(source, target)
    end

    expect { converter.convert(planned) }.to raise_error(Interrupt)
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'removes temporary files when a worker thread is killed' do
    target_converter = converter
    encoder = target_converter.instance_variable_get(:@encoder)
    started = Queue.new
    blocker = Queue.new
    allow(encoder).to receive(:encode) do |_plan, temp, _progress|
      File.binwrite(temp, 'partial')
      started << temp
      blocker.pop
    end

    thread = Thread.new { target_converter.convert(plan) }
    temp = started.pop
    expect(File.exist?(temp)).to be(true)
    thread.kill
    thread.join
    expect(File.exist?(temp)).to be(false)
  end

  it 'sanitizes temporary-file cleanup warnings' do
    directory = File.join(@dir, "bad\e[31mdir")
    FileUtils.mkdir_p(directory)
    target = File.join(directory, 'clip.mp4')
    allow(FileUtils).to receive(:remove_entry).and_wrap_original do |method, path|
      raise Errno::EACCES, 'remove failed' if File.basename(path).start_with?('.mc-')

      method.call(path)
    end

    result = nil
    stderr = capture_stderr { result = converter.convert(plan(target: target)) }

    expect(result.status).to eq(:converted)
    expect(stderr).not_to include("\e")
    expect(stderr).to include('Could not remove temporary path')
    expect(stderr).to include('\\e[31mdir')
    expect(stderr).to include('remove failed')
  end

  it 'uses short temporary filenames for long target names' do
    target = File.join(@dir, "#{'a' * 240}.mp4")

    result = converter.convert(plan(target: target))

    expect(result.status).to eq(:converted)
    expect(File.size(target)).to eq(10)
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'fails when the source is edited in place while installing the target' do
    allow_any_instance_of(MediaCompressor::TargetInstaller).to receive(:prepare_install).and_wrap_original do |method, target_plan, temp|
      stat = File.stat(@source)
      File.binwrite(@source, 'z' * 100)
      File.utime(stat.atime, stat.mtime, @source)
      method.call(target_plan, temp)
    end

    result = converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.binread(@source)).to eq('z' * 100)
    expect(File.exist?(@target)).to be(false)
    expect(Dir.children(@trash_dir)).to be_empty
  end

  it 'fails when planned target contents or identity change before conversion' do
    File.write(@target, 'original')
    stat = File.stat(@target)
    planned = plan(
      target_signature: MediaCompressor::SourceState.target_signature(@target),
      target_fingerprint: MediaCompressor::Recovery.fingerprint(@target)
    )
    File.write(@target, 'modified')
    File.utime(stat.atime, stat.mtime, @target)

    result = converter(options: default_options(reencode: true)).convert(planned)
    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('modified')
    expect(File.exist?(@source)).to be(true)

    File.write(@target, 'original')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    File.write(@target, 'replacement')
    result = converter(options: default_options(reencode: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('replacement')
    expect(File.exist?(@source)).to be(true)
  end

  it 'fingerprints an existing target inside the worker and reports the phase' do
    File.write(@target, 'original')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    events = []
    progress = lambda do |phase, fraction = nil, detail = nil|
      events << [phase, fraction, detail]
    end

    result = converter(options: default_options(reencode: true)).convert(planned, progress)

    expect(result.status).to eq(:converted)
    expect(events.first).to eq([:fingerprinting, nil, 'fingerprinting'])
    expect(planned.target_fingerprint).to match(/\A[0-9a-f]{64}\z/)
  end

  it 'returns a per-file failure when target fingerprinting fails' do
    File.write(@target, 'original')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    allow(MediaCompressor::Recovery).to receive(:fingerprint_details)
      .with(@target, preserve_atime: true).and_raise(Errno::EACCES, @target)

    result = converter(options: default_options(reencode: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('could not fingerprint target')
    expect(File.read(@target)).to eq('original')
    expect(File.exist?(@source)).to be(true)
  end

  it 'removes temporary files after a failure' do
    converter(ffmpeg: fake_ffmpeg(fail: true)).convert(plan)

    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'rejects a changed target before creating temporary files or encoding' do
    File.write(@target, 'original')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    File.write(@target, 'changed target')
    target_converter = converter(options: default_options(reencode: true))
    encoder = target_converter.instance_variable_get(:@encoder)
    expect(encoder).not_to receive(:encode)

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('target changed during conversion')
    expect(File.read(@target)).to eq('changed target')
    expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
  end

  it 'rejects conversion when the verified source directory ancestry changes' do
    nested = File.join(@dir, 'nested')
    FileUtils.mkdir_p(nested)
    source = File.join(nested, 'clip.mkv')
    File.write(source, 'x' * 100)
    scanned = MediaCompressor::DirectoryScanner.scan(@dir)
    outside = File.join(@dir, 'outside')
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, 'clip.mkv'), 'x' * 100)
    File.rename(nested, "#{nested}-moved")
    File.symlink(outside, nested)
    planned = plan(source: source, target: File.join(nested, 'clip.mp4'),
                   source_ancestry: scanned.ancestry[source])
    target_converter = converter
    encoder = target_converter.instance_variable_get(:@encoder)
    expect(encoder).not_to receive(:encode)

    result = target_converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed during conversion')
    expect(File.binread(File.join(outside, 'clip.mkv'))).to eq('x' * 100)
    expect(File.exist?(File.join(outside, 'clip.mp4'))).to be(false)
  end

  it 'rejects nonvolatile metadata changes hidden by volatile xattrs after planning' do
    metadata = MediaCompressor::FileMetadata.new(@source)
    planned = plan(
      source_signature: MediaCompressor::SourceState.signature(@source),
      source_metadata: metadata
    )
    stat = File.stat(@source)
    File.utime(stat.atime, stat.mtime, @source)
    allow(metadata).to receive(:volatile_xattrs_changed?).with(@source).and_return(true)
    allow(metadata).to receive(:matches?).with(@source).and_return(false)

    result = converter.convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('source changed since planning')
    expect(File.binread(@source)).to eq('x' * 100)
  end

  it 'rejects unverifiable temporary outputs before installing or replacing targets' do
    allow(MediaCompressor::Recovery).to receive(:fingerprint).and_wrap_original do |method, path, **kwargs|
      next nil if path.include?('.tmp/')

      method.call(path, **kwargs)
    end
    result = converter.convert(plan)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('temporary output changed during conversion')
    expect(File.exist?(@target)).to be(false)
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty

    File.write(@target, 'previous target')
    planned = plan(target_signature: MediaCompressor::SourceState.target_signature(@target))
    result = converter(options: default_options(reencode: true)).convert(planned)

    expect(result.status).to eq(:failed)
    expect(result.message).to include('temporary output changed during conversion')
    expect(File.read(@target)).to eq('previous target')
    expect(File.binread(@source)).to eq('x' * 100)
    expect(Dir.children(@trash_dir)).to be_empty
    expect(Dir.glob(File.join(@dir, '.mc-*'))).to be_empty
  end
end
