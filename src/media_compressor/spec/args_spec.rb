# frozen_string_literal: true

require 'stringio'

RSpec.describe MediaCompressor::Args do
  around do |example|
    Dir.mktmpdir('mc-args') do |dir|
      @dir = dir
      @media = File.join(dir, 'media')
      Dir.mkdir(@media)
      example.run
    end
  end

  def tty_stdin
    double('stdin', tty?: true)
  end

  def parse(*argv)
    described_class.parse(argv, stdin: tty_stdin)
  end

  it 'applies defaults for a directory' do
    options = parse(@media)

    expect(options.directory_path).to eq(@media)
    expect(options.apply).to be(false)
    expect(options.keep_originals).to be(false)
    expect(options.reencode).to be(false)
    expect(options.probe).to be(false)
    expect(options.only).to eq(%i[video audio image])
    expect(options.jobs).to be_nil
    expect(options.video_codec).to eq('hevc')
    expect(options.preset).to eq('medium')
    expect(options.image_quality).to eq(85)
    expect(options.audio_bitrate).to eq('192k')
    expect(options.flac_level).to eq(8)
    expect(options.excluded_paths).to eq([])
  end

  it 'parses every option' do
    options = parse(
      '--apply', '--keep-originals', '--reencode', '--probe',
      '--only', 'video,audio', '--limit', '3', '--jobs', '4',
      '--video-codec', 'h264', '--crf', '20', '--preset', 'slow',
      '--image-quality', '90', '--audio-bitrate', '256k', '--flac-level', '5',
      '--photos-library', @dir, '--exclude', File.join(@dir, 'skip'), '--exclude', File.join(@dir, 'also-skip'),
      '--report', File.join(@dir, 'report.json'), '--verbose', @media
    )

    expect(options.apply).to be(true)
    expect(options.keep_originals).to be(true)
    expect(options.reencode).to be(true)
    expect(options.probe).to be(true)
    expect(options.only).to eq(%i[video audio])
    expect(options.limit).to eq(3)
    expect(options.jobs).to eq(4)
    expect(options.video_codec).to eq('h264')
    expect(options.crf).to eq(20)
    expect(options.preset).to eq('slow')
    expect(options.image_quality).to eq(90)
    expect(options.audio_bitrate).to eq('256k')
    expect(options.flac_level).to eq(5)
    expect(options.photos_libraries).to eq([@dir])
    expect(options.excluded_paths).to eq([File.join(@dir, 'skip'), File.join(@dir, 'also-skip')])
    expect(options.report_path).to eq(File.join(@dir, 'report.json'))
    expect(options.verbose).to be(true)
  end

  it 'accepts long value options with an equals sign' do
    options = parse('--only=video', '--jobs=2', @media)

    expect(options.only).to eq([:video])
    expect(options.jobs).to eq(2)
  end

  it 'accepts piped file paths without a directory argument' do
    stdin = StringIO.new("/tmp/a.jpg\n/tmp/b.jpg\n")
    options = described_class.parse([], stdin: stdin)

    expect(options.directory_path).to be_nil
  end

  it 'rejects invalid arguments and option values' do
    file = File.join(@dir, 'file.txt')
    File.write(file, '')
    cases = [
      [['--app', @media], 'unrecognized option: --app'],
      [['--bogus', @media], 'unrecognized option: --bogus'],
      [['-x', @media], 'unrecognized option: -x'],
      [[], 'Missing directory.'],
      [[@media, @media], "Unrecognized arguments: #{@media}"],
      [[File.join(@dir, 'missing')], /Directory not found/],
      [[file], /Directory not found/],
      [['--only', '', @media], '--only cannot be empty.'],
      [['--only', 'video,documents', @media], 'Unknown category: documents'],
      [['--limit', '0', @media], '--limit must be a positive integer.'],
      [['--jobs', '0', @media], '--jobs must be a positive integer.'],
      [['--crf', '52', @media], '--crf must be between 0 and 51.'],
      [['--image-quality', '101', @media], '--image-quality must be between 1 and 100.'],
      [['--flac-level', '13', @media], '--flac-level must be between 0 and 12.'],
      [['--audio-bitrate', 'fast', @media], '--audio-bitrate must be a number, optionally suffixed with k.'],
      [['--apply', '--report', @media, @media], "Report path is a directory: #{@media}"],
      [['--report', File.join(@dir, 'report.json'), @media], '--report requires --apply.']
    ]

    aggregate_failures do
      cases.each do |argv, message|
        expect { parse(*argv) }.to raise_error(ArgumentError, message)
      end
    end
  end

  it 'prints help and version and exits successfully' do
    %w[--help --version].each do |flag|
      expect { parse(flag) }.to raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
    end
  end
end
