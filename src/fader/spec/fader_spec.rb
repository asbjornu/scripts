# frozen_string_literal: true

RSpec.describe 'fader.sh' do
  let(:script) { File.expand_path('../fader.sh', __dir__) }

  around do |example|
    Dir.mktmpdir('fader') do |dir|
      @dir = dir
      @bin = File.join(dir, 'bin')
      @args_file = File.join(dir, 'ffmpeg-args')
      @input = File.join(dir, 'input.mkv')
      FileUtils.mkdir_p(@bin)
      File.write(@input, 'video')
      write_fake_tools
      example.run
    end
  end

  def write_executable(path, body)
    File.write(path, "#!/usr/bin/env bash\n#{body}")
    File.chmod(0o755, path)
  end

  def write_fake_tools
    write_executable(File.join(@bin, 'ffprobe'), "printf '10.0\\n'\n")
    write_executable(File.join(@bin, 'bc'), <<~'BASH')
      read -r left operator right
      awk "BEGIN { printf \"%.1f\\n\", $left $operator $right }"
    BASH
    write_executable(
      File.join(@bin, 'ffmpeg'),
      <<~BASH
        printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
        for last; do :; done
        printf 'encoded' > "$last"
      BASH
    )
  end

  def run_fader(*args, path: "#{@bin}#{File::PATH_SEPARATOR}#{ENV['PATH']}")
    Open3.capture3({ 'PATH' => path }, script, *args)
  end

  def ffmpeg_args
    File.readlines(@args_file, chomp: true)
  end

  it 'prints usage for --help' do
    stdout, _stderr, = run_fader('--help')

    expect(stdout).to include('Usage:')
    expect(stdout).to include('Fades in and out the video and audio of a file, using ffmpeg.')
  end

  it 'requires --file' do
    stdout, stderr, = run_fader

    expect(stderr).to include('Error! Missing required argument: --file <input-file>')
    expect(stdout).to include('Usage:')
  end

  it 'requires the input file to exist' do
    stdout, stderr, = run_fader('--file', File.join(@dir, 'missing.mkv'), '--fade-in', '1')

    expect(stderr).to include('Error! Input file')
    expect(stderr).to include('does not exist.')
    expect(stdout).to include('Usage:')
  end

  it 'requires at least one fade option' do
    stdout, stderr, = run_fader('--file', @input)

    expect(stderr).to include('Error! If neither --fade-in nor --fade-out are specified, there is nothing to do.')
    expect(stdout).to include('Usage:')
  end

  it 'rejects non-numerical fade values' do
    stdout, stderr, = run_fader('--file', @input, '--fade-in', 'abc')

    expect(stderr).to include("Error! Fade-in seconds 'abc' not numerical.")
    expect(stdout).to include('Usage:')
  end

  it 'rejects a malformed resolution' do
    stdout, stderr, = run_fader('--file', @input, '--fade-out', '1', '--resolution', '1920x1080')

    expect(stderr).to include("Error! The resolution '1920x1080' is not provided in the correct 'width:height' format.")
    expect(stdout).to include('Usage:')
  end

  it 'passes the fade filters and output file to ffmpeg' do
    _stdout, stderr, status = run_fader(
      '--file', @input, '--fade-in', '1', '--fade-out', '2'
    )

    expect(status.exitstatus).to eq(0), stderr
    args = ffmpeg_args
    expect(args).to include('-filter:v', 'fade=t=in:st=0:d=1,fade=t=out:st=8.0:d=2')
    expect(args).to include('-filter:a', 'afade=t=in:st=0:d=1,afade=t=out:st=8.0:d=2')
    expect(args.last).to eq("#{@input}.mp4")
    expect(File.exist?("#{@input}.mp4")).to be(true)
  end

  it 'only applies the fade-in filter when --fade-out is omitted' do
    run_fader('--file', @input, '--fade-in', '1')

    args = ffmpeg_args
    expect(args).to include('-filter:v', 'fade=t=in:st=0:d=1')
    expect(args).to include('-filter:a', 'afade=t=in:st=0:d=1')
  end

  it 'scales the output and names it with the resolution' do
    run_fader('--file', @input, '--fade-out', '1', '--resolution', '1920:1080')

    args = ffmpeg_args
    expect(args).to include('-filter:v', 'fade=t=out:st=9.0:d=1,scale=1920:1080')
    expect(args.last).to eq("#{@input}_1920x1080.mp4")
    expect(File.exist?("#{@input}_1920x1080.mp4")).to be(true)
  end

  it 'prints probe and timing details in verbose mode' do
    stdout, _stderr, = run_fader('--file', @input, '--fade-out', '2', '--verbose')

    expect(stdout).to include("Input file: #{@input}.")
    expect(stdout).to include('Video length: 10.0 seconds.')
    expect(stdout).to include('Fade out start time: 8.0 seconds.')
  end

  it 'fails when ffmpeg is missing' do
    path = "#{@bin}#{File::PATH_SEPARATOR}/bin#{File::PATH_SEPARATOR}/usr/bin"
    File.delete(File.join(@bin, 'ffmpeg'))

    _stdout, _stderr, status = run_fader('--file', @input, '--fade-in', '1', path: path)

    expect(status.exitstatus).not_to eq(0)
  end
end
