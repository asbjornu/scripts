# frozen_string_literal: true

require 'fileutils'

RSpec.describe MediaCompressor::Planner do
  def default_options(overrides = {})
    MediaCompressor::Options.new({
      apply: false,
      keep_originals: false,
      reencode: false,
      only: %i[video audio image],
      video_codec: 'hevc',
      photos_libraries: []
    }.merge(overrides))
  end

  def video_info(overrides = {})
    { video_codec: 'h264', video_streams: 1, audio_codecs: %w[aac], audio_streams: 1, subtitles: 0, duration: 10.0 }.merge(overrides)
  end

  around do |example|
    Dir.mktmpdir('mc-planner') do |dir|
      @dir = dir
      example.run
    end
  end

  def file(name, content = 'x' * 100)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  def plan(path, probe: nil, options: default_options)
    described_class.new(options, probe: probe).plan([path])
  end

  it 'plans a video remux to MP4 when audio needs conversion' do
    path = file('clip.mkv')
    probe = instance_double(
      MediaCompressor::Probe,
      video: video_info(audio_codecs: %w[pcm_s16le], audio_bit_depths: [16])
    )

    plans, skips = plan(path, probe: probe, options: default_options(video_codec: 'h264'))

    expect(skips).to be_empty
    expect(plans.length).to eq(1)
    expect(plans.first.kind).to eq(:video_remux)
    expect(plans.first.target).to eq(File.join(@dir, 'clip.mp4'))
  end

  it 'plans an audio conversion to FLAC' do
    path = file('sound.wav')
    probe = instance_double(
      MediaCompressor::Probe,
      audio: { audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100, channels: 2, duration: 1.0 }
    )

    plans, = plan(path, probe: probe)

    expect(plans.first.category).to eq(:audio)
    expect(plans.first.target).to eq(File.join(@dir, 'sound.flac'))
    expect(plans.first.note).to eq('pcm_s16le -> FLAC')
  end

  it 'plans an image conversion to HEIC' do
    path = file('photo.jpeg')

    plans, = plan(path)

    expect(plans.first.category).to eq(:image)
    expect(plans.first.target).to eq(File.join(@dir, 'photo.heic'))
  end

  it 'reports planning progress' do
    paths = [file('a.jpg'), file('b.jpg')]
    updates = []

    described_class.new(default_options).plan(paths) { |done, total| updates << [done, total] }

    expect(updates).to eq([[1, 2], [2, 2]])
  end

  it 'reports plan resolution stages' do
    path = file('photo.jpg')
    stages = []

    described_class.new(default_options).plan([path], discovered: true, stage: ->(text) { stages << text })

    expect(stages).to include('Resolving discovered outputs', a_string_starting_with('Checking plan conflicts:'))
  end

  it 'skips an already efficient HEVC MP4' do
    path = file('clip.mp4')
    probe = instance_double(MediaCompressor::Probe, video: video_info(video_codec: 'hevc'))

    plans, skips = plan(path, probe: probe)

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:not_convertible)
  end

  it 'skips audio with attachment, data streams, or attached artwork' do
    path = file('sound.wav')
    base = { audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100, channels: 2, duration: 1.0 }
    [
      [{ unsupported_streams: 1 }, :unsupported_streams],
      [{ attached_pictures: 1 }, :attached_picture]
    ].each do |override, reason|
      probe = instance_double(MediaCompressor::Probe, audio: base.merge(override))
      plans, skips = plan(path, probe: probe)

      expect(plans).to be_empty
      expect(skips.first.reason).to eq(reason)
    end
  end

  it 'skips unsupported PCM audio variants during planning' do
    path = file('sound.wav')
    cases = [
      [{ audio_codecs: %w[pcm_s64le], audio_streams: 1, sample_rate: 48_000, channels: 2, duration: 1.0 }, :pcm64],
      [{ audio_codecs: %w[pcm_f32le], audio_streams: 1, sample_rate: 48_000, channels: 2, duration: 1.0 }, :float_pcm],
      [{ audio_codecs: %w[pcm_s32le], audio_streams: 1, sample_rate: 44_100, channels: 2, duration: 1.0,
         audio_bit_depths: [32] }, :pcm32],
      [{ audio_codecs: %w[pcm_f16le], audio_streams: 1, sample_rate: 44_100, channels: 2, duration: 1.0,
         audio_bit_depths: [16] }, :float_pcm]
    ]

    cases.each do |audio, reason|
      probe = instance_double(MediaCompressor::Probe, audio: audio)
      plans, skips = plan(path, probe: probe)

      expect(plans).to be_empty
      expect(skips.first.reason).to eq(reason)
    end
  end

  it 'skips multi-page TIFFs' do
    path = File.join(@dir, 'multi.tiff')
    bytes = 'II'.b + [42].pack('v') + [8].pack('V') + [0].pack('v') + [14].pack('V')
    File.binwrite(path, bytes)

    plans, skips = plan(path)

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:multipage_tiff)
  end

  it 'skips files that change while probing or checking animation' do
    path = file('clip.mkv')
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:video).with(path, scan_packets: false) do
      File.write(path, 'changed while probing')
      video_info
    end

    plans, skips = plan(path, probe: probe)

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:source_changed)

    png = file('photo.png')
    allow(MediaCompressor::Paths).to receive(:animated_png?).with(png) do
      File.write(png, 'changed while checking')
      false
    end
    plans, skips = plan(png)

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:source_changed)
  end

  it 'rejects cached metadata captured before a source change' do
    path = file('clip.mkv')
    metadata = MediaCompressor::FileMetadata.new(path)
    File.write(path, 'changed after metadata capture')

    plans, skips = described_class.new(default_options, metadata: { path => metadata }).plan([path])

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:source_changed)
  end

  it 'captures source metadata before planning probes' do
    path = file('clip.mkv')
    order = []
    allow(MediaCompressor::FileMetadata).to receive(:new).and_wrap_original do |method, arg|
      order << :metadata
      method.call(arg)
    end
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:video).with(path, scan_packets: false) do
      order << :probe
      video_info(audio_codecs: %w[pcm_s16le], audio_bit_depths: [16])
    end

    plans, = plan(path, probe: probe)

    expect(order).to eq(%i[metadata probe])
    expect(plans.first.source_metadata).to be_a(MediaCompressor::FileMetadata)
  end

  it 'disambiguates case-insensitive and Unicode-normalized destination conflicts' do
    jpg = file('photo.jpg')
    png = file('PHOTO.png')
    allow(MediaCompressor::Paths).to receive(:case_insensitive_directory?).and_return(true)

    plans, skips = described_class.new(default_options).plan([jpg, png])

    expect(skips).to be_empty
    expect(plans.map(&:target)).to contain_exactly(
      File.join(@dir, 'photo.jpg.heic'),
      File.join(@dir, 'PHOTO.png.heic')
    )

    unicode_jpg = file("caf\u00e9.jpg")
    unicode_png = file("cafe\u0301.png")
    plans, skips = described_class.new(default_options).plan([unicode_jpg, unicode_png])

    expect(skips).to be_empty
    expect(plans.map(&:target)).to contain_exactly(
      File.join(@dir, "caf\u00e9.jpg.heic"),
      File.join(@dir, "cafe\u0301.png.heic")
    )
  end

  it 'skips destinations matching exclusions by case on case-insensitive filesystems' do
    source = file('Photo.jpg')
    excluded = File.join(@dir, 'photo.heic')
    allow(MediaCompressor::Paths).to receive(:case_insensitive_directory?).and_return(true)

    plans, skips = plan(source, options: default_options(excluded_paths: [excluded]))

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:excluded)
  end

  it 'skips unsupported media content and unknown audio codecs' do
    path = file('legacy.wav')
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:audio).with(path, scan_packets: false).and_raise(
      MediaCompressor::UnsupportedMediaError, 'Invalid data found when processing input'
    )
    plans, skips = plan(path, probe: probe)
    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:unsupported)

    unknown = file('unknown.wav')
    unknown_probe = instance_double(
      MediaCompressor::Probe,
      audio: { audio_codecs: [nil], audio_streams: 1, sample_rate: 44_100, channels: 1, duration: 1.0 }
    )
    plans, skips = plan(unknown, probe: unknown_probe)
    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:unsupported_audio)
  end

  it 'skips raw, compressed and unsupported formats' do
    reasons = %w[negative.cr2 archive.flac notes.txt].map do |name|
      _, skips = plan(file(name))
      skips.first.reason
    end

    expect(reasons).to eq(%i[raw already_compressed unsupported])
  end

  it 'skips files inside direct and symlinked Apple Photos libraries' do
    direct = file('Library.photoslibrary/originals/direct.jpeg')
    library = File.join(@dir, 'LinkLibrary.photoslibrary', 'originals')
    FileUtils.mkdir_p(library)
    link = File.join(@dir, 'photos-link')
    File.symlink(File.dirname(library), link)
    symlinked = file('photos-link/originals/photo.jpeg')

    [direct, symlinked].each do |path|
      _, skips = plan(path)

      expect(skips.first.reason).to eq(:photos_library)
    end
  end

  it 'skips files inside macOS package directories' do
    path = file('Ideas.band/Media/Audio Files/take.caf')

    _, skips = plan(path)

    expect(skips.first.reason).to eq(:project_package)
  end

  it 'skips excluded sources, destination files, and resolved existing outputs' do
    skipped_dir = File.join(@dir, 'skip')
    path = file('skip/clip.mov')
    _, skips = plan(path, options: default_options(excluded_paths: [skipped_dir]))
    expect(skips.first.reason).to eq(:excluded)

    source = file('photo.jpg')
    target = file('photo.heic', 'existing')
    plans, skips = plan(source, options: default_options(excluded_paths: [target]))
    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:excluded)
    expect(skips.first.message).to include('excluded')

    existing = file('clip.mp4', 'existing')
    missing = File.join(@dir, 'clip.mkv')
    plans, skips = plan(missing, options: default_options(reencode: true, excluded_paths: [existing]))
    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:excluded)
  end

  it 'skips a disambiguated plan whose conflict-retargeted destination is excluded' do
    jpg = file('photo.jpg')
    png = file('photo.png')
    excluded_target = File.join(@dir, 'photo.jpg.heic')
    options = default_options(excluded_paths: [excluded_target])

    plans, skips = described_class.new(options).plan([jpg, png])

    expect(plans.map(&:source)).to eq([png])
    expect(plans.first.target).to eq(File.join(@dir, 'photo.png.heic'))
    expect(skips.first.source).to eq(jpg)
    expect(skips.first.reason).to eq(:excluded)
    expect(plans.map(&:target)).not_to include(excluded_target)
  end

  it 'skips literal and resolved paths inside Trash directories' do
    literal = file('.Trash/clip.mov')
    real = File.join(@dir, 'real')
    FileUtils.mkdir_p(File.join(real, '.Trash'))
    nested = File.join(real, '.Trash', 'nested.mov')
    File.write(nested, 'x' * 100)
    link = File.join(@dir, 'link')
    File.symlink(real, link)

    _, literal_skips = plan(literal)
    _, resolved_skips = plan(File.join(link, '.Trash', 'nested.mov'))

    expect(literal_skips.first.reason).to eq(:trash_directory)
    expect(resolved_skips.first.reason).to eq(:trash_directory)
  end

  it 'skips symbolic links' do
    path = file('link.mkv')
    File.delete(path)
    File.symlink(file('target.mkv'), path)

    _, skips = plan(path)

    expect(skips.first.reason).to eq(:symlink)
  end

  it 'replaces an existing target when the original still exists' do
    source = file('photo.jpg')
    target = file('photo.heic', 'existing')

    plans, skips = plan(source)

    expect(skips).to be_empty
    expect(plans.map(&:source)).to eq([source])
    expect(plans.first.target).to eq(target)
    expect(plans.first.target_signature).not_to be_nil
  end

  it 'skips categories excluded by --only' do
    path = file('sound.wav')

    _, skips = plan(path, options: default_options(only: [:video]))

    expect(skips.first.reason).to eq(:not_selected)
  end

  it 'skips animated PNGs' do
    path = File.join(@dir, 'animated.png')
    png = "\x89PNG\r\n\x1a\n".b
    File.binwrite(path, "#{png}#{png_chunk('IHDR', "\x00" * 13)}#{png_chunk('acTL')}#{png_chunk('IDAT')}")

    _, skips = plan(path)

    expect(skips.first.reason).to eq(:animated)
  end

  it 'plans a re-encode for an existing converted output and keeps it with --keep-originals' do
    target = file('clip.mp4')
    missing = File.join(@dir, 'clip.mkv')

    plans, skips = plan(missing, options: default_options(reencode: true))
    expect(skips).to be_empty
    expect(plans.first.source).to eq(target)
    expect(plans.first.in_place).to be(true)

    plans, skips = plan(missing, options: default_options(reencode: true, keep_originals: true))
    expect(skips).to be_empty
    expect(plans.first.source).to eq(target)
    expect(plans.first.target).to eq(File.join(@dir, 'clip.compressed.mp4'))
    expect(plans.first.in_place).to be(false)
  end

  it 'applies video policy checks to an existing converted output' do
    target = file('clip.mp4')
    missing = File.join(@dir, 'clip.mkv')
    probe = instance_double(MediaCompressor::Probe, video: video_info(subtitles: 1))

    plans, skips = plan(missing, probe: probe, options: default_options(reencode: true))

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:not_convertible)
    expect(skips.first.message).to include('subtitle streams')
    expect(target).to eq(File.join(@dir, 'clip.mp4'))
  end

  it 'defers existing target fingerprints until after planning and skips them in dry runs' do
    source = file('clip.mkv')
    file('clip.mp4', 'target')

    plans, skips = plan(source, options: default_options(reencode: true, apply: true))
    expect(skips).to be_empty
    expect(plans.first.target_signature).not_to be_nil
    expect(plans.first.target_plan_signature).not_to be_nil
    expect(plans.first.target_metadata).not_to be_nil
    expect(plans.first.target_fingerprint).to be_nil

    plans, = plan(source, options: default_options(reencode: true))
    expect(plans.first.target_fingerprint).to be_nil
  end

  it 'does not probe case sensitivity during dry-run planning' do
    source = file('photo.jpg')
    expect(MediaCompressor::Paths).not_to receive(:probe_case_insensitivity)

    plans, skips = plan(source)

    expect(skips).to be_empty
    expect(plans.length).to eq(1)
  end

  it 'skips audio shorter than the minimum FLAC block size' do
    path = file('sound.wav')
    probe = instance_double(
      MediaCompressor::Probe,
      audio: { audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100,
               channels: 2, duration: 15.0 / 44_100, audio_durations: [15.0 / 44_100] }
    )

    plans, skips = plan(path, probe: probe)

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:too_short)
  end

  it 'skips hard-linked inputs that share an inode' do
    first = file('first.mkv')
    second = File.join(@dir, 'second.mkv')
    File.link(first, second)

    plans, skips = described_class.new(default_options).plan([first, second])

    expect(plans).to be_empty
    expect(skips.map(&:reason)).to eq(%i[conflicting_target conflicting_target])
  end

  it 'replaces discovered compressed outputs with and without --reencode' do
    jpg = file('photo.jpg')
    heic = file('photo.heic', 'existing')

    [false, true].each do |reencode|
      plans, skips = described_class.new(default_options(reencode: reencode)).plan([jpg, heic], discovered: true)

      expect(plans.map(&:source)).to eq([jpg])
      expect(plans.first.target).to eq(heic)
      expect(skips.find { |skip| skip.source == heic }.reason).to eq(:already_compressed)
      expect(skips.map(&:reason)).not_to include(:conflicting_target)
    end
  end

  it 'replaces discovered video outputs with and without --reencode' do
    mov = file('clip.mov')
    mp4 = file('clip.mp4', 'existing')
    remux_probe = instance_double(
      MediaCompressor::Probe,
      video: video_info(audio_codecs: %w[pcm_s16le], audio_bit_depths: [16])
    )
    encode_probe = instance_double(MediaCompressor::Probe, video: video_info)

    [[default_options, remux_probe], [default_options(reencode: true), encode_probe]].each do |options, probe|
      plans, skips = described_class.new(options, probe: probe).plan([mov, mp4], discovered: true)

      expect(plans.map(&:source)).to eq([mov])
      expect(plans.first.target).to eq(mp4)
      expect(skips.find { |skip| skip.source == mp4 }.reason).to eq(:already_compressed)
      expect(skips.map(&:reason)).not_to include(:conflicting_target)
    end
  end

  it 'matches discovered outputs using filesystem-aware identity' do
    mov = file('clip.mov')
    mp4_path = File.join(@dir, 'clip.MP4')
    File.write(mp4_path, 'existing')
    probe = instance_double(MediaCompressor::Probe, video: video_info)
    allow(MediaCompressor::Paths).to receive(:case_insensitive_directory?).and_return(true)

    plans, skips = described_class.new(
      default_options(reencode: true), probe: probe
    ).plan([mov, mp4_path], discovered: true)

    expect(plans.map(&:source)).to eq([mov])
    expect(skips.find { |skip| skip.source == mp4_path }.reason).to eq(:already_compressed)
    expect(skips.map(&:reason)).not_to include(:conflicting_target)
  end

  it 'plans a discovered output when its sibling source is not convertible' do
    mov = file('clip.mov')
    mp4 = file('clip.mp4', 'existing')
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:video).with(mov, scan_packets: false).and_return(video_info(subtitles: 1))
    allow(probe).to receive(:video).with(mp4, scan_packets: false).and_return(video_info)

    plans, skips = described_class.new(
      default_options(reencode: true), probe: probe
    ).plan([mov, mp4], discovered: true)

    expect(plans.map(&:source)).to eq([mp4])
    expect(plans.first.in_place).to be(true)
    expect(skips.map(&:reason)).to include(:not_convertible)
    expect(skips.map(&:reason)).not_to include(:already_compressed)
  end

  it 'disambiguates explicitly requested MP4 inputs with --reencode' do
    mov = file('clip.mov')
    mp4 = file('clip.mp4', 'existing')
    probe = instance_double(MediaCompressor::Probe, video: video_info)

    plans, skips = described_class.new(
      default_options(reencode: true), probe: probe
    ).plan([mov, mp4])

    expect(skips).to be_empty
    expect(plans.map(&:source)).to contain_exactly(mov, mp4)
    expect(plans.find { |plan| plan.source == mov }.target).to eq(File.join(@dir, 'clip.mov.mp4'))
    expect(plans.find { |plan| plan.source == mp4 }.target).to eq(mp4)
  end

  it 'does not suppress a discovered output hard-linked to another input' do
    first = file('a.jpg')
    second = file('b.jpg')
    target = File.join(@dir, 'a.heic')
    File.link(second, target)

    plans, skips = described_class.new(
      default_options(reencode: true)
    ).plan([first, second, target], discovered: true)

    expect(skips.map(&:source)).not_to include(second)
    expect(plans.map(&:source)).to contain_exactly(first, second)
    expect(plans.find { |plan| plan.source == first }.target).to eq(File.join(@dir, 'a.jpg.heic'))
    expect(plans.find { |plan| plan.source == second }.target).to eq(File.join(@dir, 'b.heic'))
    expect(File.identical?(second, target)).to be(true)
  end

  it 'restores a discovered output when disambiguated siblings move away from it' do
    mov = file('clip.mov')
    mkv = file('clip.mkv')
    mp4 = file('clip.mp4', 'existing')
    probe = instance_double(MediaCompressor::Probe, video: video_info)

    plans, skips = described_class.new(
      default_options(reencode: true), probe: probe
    ).plan([mov, mkv, mp4], discovered: true)

    expect(plans.map(&:source)).to contain_exactly(mov, mkv, mp4)
    expect(plans.find { |plan| plan.source == mov }.target).to eq(File.join(@dir, 'clip.mov.mp4'))
    expect(plans.find { |plan| plan.source == mkv }.target).to eq(File.join(@dir, 'clip.mkv.mp4'))
    expect(plans.find { |plan| plan.source == mp4 }.in_place).to be(true)
    expect(skips.map(&:reason)).not_to include(:conflicting_target)
  end

  it 'reconsiders a discovered output when all sibling plans conflict' do
    mov = file('clip.mov')
    mkv = File.join(@dir, 'clip.mkv')
    File.link(mov, mkv)
    mp4 = file('clip.mp4', 'existing')
    probe = instance_double(MediaCompressor::Probe, video: video_info)

    plans, skips = described_class.new(
      default_options(reencode: true), probe: probe
    ).plan([mov, mkv, mp4], discovered: true)

    expect(plans.map(&:source)).to eq([mp4])
    expect(plans.first.in_place).to be(true)
    expect(skips.select { |skip| skip.reason == :conflicting_target }.map(&:source))
      .to contain_exactly(mov, mkv)
  end

  it 'disambiguates plans whose destination is a listed or hard-linked compressed output' do
    jpg = file('photo.jpg')
    heic = File.join(@dir, 'photo.heic')
    File.link(jpg, heic)

    plans, skips = described_class.new(
      default_options(reencode: true, apply: true)
    ).plan([jpg, heic])

    expect(plans.map(&:source)).to eq([jpg])
    expect(plans.first.target).to eq(File.join(@dir, 'photo.jpg.heic'))
    expect(skips.map(&:reason)).to include(:already_compressed)
    expect(skips.map(&:reason)).not_to include(:conflicting_target)
    expect(File.identical?(jpg, heic)).to be(true)

    other_jpg = file('other.jpg')
    other_heic = file('other.heic', 'existing')
    plans, skips = described_class.new(default_options(reencode: true)).plan([other_jpg, other_heic])

    expect(plans.map(&:source)).to eq([other_jpg])
    expect(plans.first.target).to eq(File.join(@dir, 'other.jpg.heic'))
    expect(skips.map(&:reason)).to include(:already_compressed)
    expect(skips.map(&:reason)).not_to include(:conflicting_target)
  end

  it 'disambiguates inputs that would produce the same destination' do
    jpg = file('photo.jpg')
    png = file('photo.png')

    plans, skips = described_class.new(default_options).plan([jpg, png])

    expect(skips).to be_empty
    expect(plans.map(&:target)).to contain_exactly(
      File.join(@dir, 'photo.jpg.heic'),
      File.join(@dir, 'photo.png.heic')
    )
  end

  it 'disambiguates destinations that are another input source' do
    mov = file('clip.mov')
    mp4 = file('clip.mp4')

    plans, skips = described_class.new(default_options(reencode: true, keep_originals: true)).plan([mov, mp4])

    expect(skips).to be_empty
    expect(plans.map(&:source)).to contain_exactly(mov, mp4)
    expect(plans.find { |plan| plan.source == mov }.target).to eq(File.join(@dir, 'clip.mov.mp4'))
    expect(plans.find { |plan| plan.source == mp4 }.target).to eq(File.join(@dir, 'clip.compressed.mp4'))
  end

  it 'disambiguates a plan whose destination is a skipped input' do
    mov = file('clip.mov')
    mp4 = file('clip.mp4')
    probe = instance_double(MediaCompressor::Probe)
    allow(probe).to receive(:video).with(mov, scan_packets: false).and_return(video_info)
    allow(probe).to receive(:video).with(mp4, scan_packets: false).and_return(video_info(subtitles: 1))

    plans, skips = described_class.new(default_options(reencode: true), probe: probe).plan([mov, mp4])

    expect(plans.map(&:source)).to eq([mov])
    expect(plans.first.target).to eq(File.join(@dir, 'clip.mov.mp4'))
    expect(skips.map(&:reason)).to contain_exactly(:not_convertible)
    expect(skips.first.source).to eq(mp4)
  end

  it 'restores suppressed probe failures when sibling plans move away' do
    mov = file('clip.mov')
    mkv = file('clip.mkv')
    mp4 = file('clip.mp4', 'existing')
    probe = instance_double(MediaCompressor::Probe)
    video = video_info(audio_codecs: %w[pcm_s16le], audio_bit_depths: [16])
    allow(probe).to receive(:video).with(mov, scan_packets: false).and_return(video)
    allow(probe).to receive(:video).with(mkv, scan_packets: false).and_return(video)
    allow(probe).to receive(:video).with(mp4, scan_packets: false).and_raise(MediaCompressor::ProbeError, 'probe failed')

    plans, skips = described_class.new(default_options, probe: probe).plan([mov, mkv, mp4], discovered: true)

    expect(plans.map(&:target)).to contain_exactly(
      File.join(@dir, 'clip.mov.mp4'),
      File.join(@dir, 'clip.mkv.mp4')
    )
    restored = skips.find { |skip| skip.source == mp4 }
    expect(restored.reason).to eq(:probe_failed)
    expect(restored.message).to eq('probe failed')
  end

  it 'reports disambiguated target metadata errors as per-file planning failures' do
    jpg = file('photo.jpg')
    png = file('photo.png')
    file('photo.jpg.heic', 'existing')
    allow(MediaCompressor::FileMetadata).to receive(:new).and_wrap_original do |method, path|
      raise Errno::EACCES, path if path == File.join(@dir, 'photo.jpg.heic')

      method.call(path)
    end

    plans, skips = described_class.new(default_options).plan([jpg, png])

    expect(plans.map(&:source)).to eq([png])
    expect(plans.first.target).to eq(File.join(@dir, 'photo.png.heic'))
    failed = skips.find { |skip| skip.source == jpg }
    expect(failed.reason).to eq(:planning_failed)
    expect(failed.message).to include('photo.jpg.heic')
  end

  it 'skips a disambiguated plan whose target is not replaceable' do
    wav = file('song.wav')
    aiff = file('song.aiff')
    FileUtils.mkdir_p(File.join(@dir, 'song.wav.flac'))

    plans, skips = described_class.new(default_options).plan([wav, aiff])

    expect(plans.map(&:source)).to eq([aiff])
    expect(plans.first.target).to eq(File.join(@dir, 'song.aiff.flac'))
    expect(skips.map(&:reason)).to eq([:target_exists])
    expect(skips.first.source).to eq(wav)
  end

  it 'reconciles discovered output conflicts until no suppressed output is unclaimed' do
    names = %w[clip.mov clip.mkv clip.mp4 clip.compressed.mov clip.compressed.mp4]
    paths = names.map { |name| file(name) }

    plans, skips = described_class.new(
      default_options(reencode: true, keep_originals: true)
    ).plan(paths, discovered: true)

    expect(skips).to be_empty
    expect(plans.map(&:source)).to contain_exactly(*paths)
    compressed = plans.find { |plan| plan.source == File.join(@dir, 'clip.compressed.mp4') }
    expect(compressed.target).to eq(File.join(@dir, 'clip.compressed.compressed.mp4'))
  end

  it 'skips scanned files whose directory ancestry changes before planning' do
    path = file('nested/photo.jpg')
    scanned = MediaCompressor::DirectoryScanner.scan(@dir)
    outside = File.join(@dir, 'outside')
    FileUtils.mkdir_p(outside)
    File.write(File.join(outside, 'photo.jpg'), 'outside')
    nested = File.join(@dir, 'nested')
    File.rename(nested, "#{nested}-moved")
    File.symlink(outside, nested)

    plans, skips = described_class.new(default_options).plan(scanned)

    expect(plans).to be_empty
    expect(skips.first.source).to eq(path)
    expect(skips.first.reason).to eq(:source_changed)
  end

  it 'rejects nonvolatile metadata changes even when volatile xattrs changed' do
    path = file('clip.mkv')
    metadata = MediaCompressor::FileMetadata.new(path)
    stat = File.stat(path)
    File.utime(stat.atime, stat.mtime, path)
    allow(metadata).to receive(:volatile_xattrs_changed?).and_return(true)
    allow(metadata).to receive(:matches?).and_return(false)

    plans, skips = described_class.new(default_options, metadata: { path => metadata }).plan([path])

    expect(plans).to be_empty
    expect(skips.first.reason).to eq(:source_changed)
  end
end
