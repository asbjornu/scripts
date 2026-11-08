# frozen_string_literal: true

require 'json'
require 'shellwords'
require 'stringio'

require 'fileutils'

RSpec.describe MediaCompressor::CLI do
  around do |example|
    Dir.mktmpdir('mc-cli') do |dir|
      @root = dir
      @dir = File.join(dir, 'media')
      FileUtils.mkdir_p(@dir)
      example.run
    end
  end

  def write_file(name, content = 'x' * 100)
    path = File.join(@dir, name)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, content)
    path
  end

  def with_fake_tools
    bin = File.join(@root, 'bin')
    FileUtils.mkdir_p(bin)
    write_fake_tools(bin)
    original_path = ENV['PATH']
    ENV['PATH'] = "#{bin}#{File::PATH_SEPARATOR}#{original_path}"
    yield
  ensure
    ENV['PATH'] = original_path
  end

  def capture_output
    original_stdout = $stdout
    original_stderr = $stderr
    $stdout = StringIO.new
    $stderr = StringIO.new
    yield
    [$stdout.string, $stderr.string]
  ensure
    $stdout = original_stdout
    $stderr = original_stderr
  end

  describe '#run' do
    it 'dry-runs a planned conversion with the default options' do
      write_file('clip.mkv')

      expect { expect(described_class.new([@dir]).run).to eq(0) }
        .to output(/Mode: dry run.*clip\.mkv.*Planned conversions: 1 files/m).to_stdout
    end

    it 'probes codecs and explains conversion reasons during dry runs' do
      probe_dir = File.join(@dir, 'probe')
      reason_dir = File.join(@dir, 'reason')
      FileUtils.mkdir_p([probe_dir, reason_dir])
      File.write(File.join(probe_dir, 'clip.mp4'), 'x' * 100)
      File.write(File.join(reason_dir, 'clip.mov'), 'x' * 100)

      with_fake_tools do
        expect do
          expect(described_class.new(['--dry-run', '--probe', '--only', 'video', probe_dir]).run).to eq(0)
        end.to output(/Codec and stream checks are enabled.*not convertible: 1/m).to_stdout
        expect do
          expect(described_class.new(['--dry-run', '--probe', '--reencode', '--only', 'video', reason_dir]).run).to eq(0)
        end.to output(%r{clip\.mov -> clip\.mp4 \[encode: H\.264/AAC -> HEVC/AAC\]}).to_stdout
      end
    end

    it 'excludes configured subfolders from directory scans' do
      write_file('keep.mkv')
      write_file('ignored/clip.mkv')

      output, = capture_output do
        status = described_class.new(['--exclude', File.join(@dir, 'ignored'), @dir]).run
        expect(status).to eq(0)
      end

      expect(output).to include('keep.mkv')
      expect(output).not_to include('clip.mkv')
    end

    it 'scans nested directories recursively' do
      write_file('nested/deeper/clip.mkv')
      write_file('nested/notes.txt')

      expect { expect(described_class.new([@dir]).run).to eq(0) }
        .to output(%r{nested/deeper/clip\.mkv.*Planned conversions: 1 files}m).to_stdout
    end

    it 'returns errors for missing arguments or directories' do
      expect { expect(described_class.new([], stdin: double(tty?: true)).run).to eq(1) }
        .to output(/Error! Missing directory\./).to_stderr
      expect { expect(described_class.new([File.join(@root, 'missing')]).run).to eq(1) }
        .to output(/Error! Directory not found/).to_stderr
    end

    it 'reads piped file paths from standard input and converts them' do
      source = write_file('nested/clip.mkv')
      target = File.join(@dir, 'nested', 'clip.mp4')

      with_fake_tools do
        expect { expect(described_class.new([], stdin: StringIO.new("#{source}\n")).run).to eq(0) }
          .to output(/Input: standard input.*clip\.mkv.*Planned conversions: 1 files/m).to_stdout
        expect do
          expect(described_class.new(
            ['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264'],
            stdin: StringIO.new("#{source}\n")
          ).run).to eq(0)
        end.to output(/Converted: 1 files/).to_stdout
      end

      expect(File.exist?(source)).to be(false)
      expect(Dir.children(File.join(@root, 'trash'))).to include('clip.mkv')
      expect(File.size(target)).to eq(10)
    end

    it 'requires a Trash command before encoding files that will be disposed of' do
      write_file('clip.mkv')
      marker = File.join(@root, 'encoded')
      with_fake_tools do
        write_executable(File.join(@root, 'bin', 'ffmpeg'),
                         "#!/usr/bin/env bash\ntouch #{Shellwords.escape(marker)}\nexit 0\n")
        allow(MediaCompressor::Trash).to receive(:available?).and_return(false)

        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264', @dir]).run).to eq(1)
        end.to output(/Missing required command: trash/).to_stderr
      end
      expect(File.exist?(marker)).to be(false)
    end

    it 'requires hard-link support in destination directories before encoding' do
      write_file('clip.mkv')
      marker = File.join(@root, 'encoded')
      with_fake_tools do
        write_executable(File.join(@root, 'bin', 'ffmpeg'),
                         "#!/usr/bin/env bash\ntouch #{Shellwords.escape(marker)}\nexit 0\n")
        allow(File).to receive(:link).and_raise(Errno::EPERM, 'hard links unsupported')

        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264', @dir]).run).to eq(1)
        end.to output(/hard links are not supported/).to_stderr
      end
      expect(File.exist?(marker)).to be(false)
    end

    it 'does not require Trash for a new target with --keep-originals' do
      write_file('clip.mkv')
      with_fake_tools do
        allow(MediaCompressor::Trash).to receive(:available?).and_return(false)

        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264',
                                      '--keep-originals', @dir]).run).to eq(0)
        end.to output(/Converted: 1 files/).to_stdout
      end
      expect(File.exist?(File.join(@dir, 'clip.mp4'))).to be(true)
    end

    it 'does not claim converted files were untouched after interruption' do
      write_file('clip.mkv')
      allow_any_instance_of(MediaCompressor::JobRunner).to receive(:run).and_raise(Interrupt)

      with_fake_tools do
        expect { expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264', @dir]).run).to eq(130) }
          .to output(/Interrupted\. Some files may already have been converted\./).to_stderr
      end
    end

    it 'prints help and version and exits successfully' do
      expect { described_class.new(['--help']).run }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
        .and output(/Usage:/).to_stdout
      expect { described_class.new(['--version']).run }
        .to raise_error(SystemExit) { |error| expect(error.status).to eq(0) }
        .and output(/1\.0\.0/).to_stdout
    end

    it 'converts an in-place MP4 using the ffmpeg tools on PATH' do
      source = write_file('clip.mp4')
      with_fake_tools do
        expect { expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264', @dir]).run).to eq(0) }
          .to output(/Converted: 1 files/).to_stdout
      end

      expect(File.size(source)).to eq(10)
      expect(Dir.children(File.join(@root, 'trash'))).to include('clip.mp4')
    end

    it 'continues other files when one target cannot be fingerprinted' do
      bad = write_file('bad.mp4')
      good = write_file('good.mov')
      good_target = write_file('good.mp4')
      allow(MediaCompressor::Recovery).to receive(:fingerprint_details).and_wrap_original do |method, path, **kwargs|
        raise Errno::EACCES, path if path == bad

        method.call(path, **kwargs)
      end

      with_fake_tools do
        output, = capture_output do
          status = described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec',
                                        'h264', '--jobs', '1', @dir]).run
          expect(status).to eq(1)
        end
        expect(output).to include('Converted: 1 files')
        expect(output).to match(/Failed:\s+1 files/)
      end

      expect(File.size(bad)).to eq(100)
      expect(File.exist?(good)).to be(false)
      expect(File.size(good_target)).to eq(10)
    end

    it 'sanitizes terminal control bytes in non-TTY verbose output' do
      source = write_file("evil\e[31m.mkv")
      status = nil
      output = nil
      with_fake_tools do
        output, = capture_output do
          status = described_class.new(['--apply', '--reencode', '--verbose', '--only', 'video', '--video-codec', 'h264', @dir]).run
        end
      end

      expect(status).to eq(0)
      expect(output).not_to include("\e")
      expect(output).to include('\\e')
      expect(File.exist?(source)).to be(false)
    end

    it 'defers packet duration probing until after eligibility and limit selection' do
      write_file('keep.mkv')
      write_file('other.mkv')
      write_file('skip.mkv')
      packet_log = File.join(@root, 'packet-probes.log')
      ffprobe = <<~BASH
        #!/usr/bin/env bash
        for last; do :; done
        if [[ "$*" == *"packet=stream_index"* ]]; then
          printf '%s\n' "$*" >> #{Shellwords.escape(packet_log)}
          printf '0,0.0,0.0,1.0\n'
        elif [[ "$last" == *"skip.mkv"* ]]; then
          printf '%s\n' '{"streams":[{"index":0,"codec_type":"video","codec_name":"h264","disposition":{"attached_pic":0}},{"index":1,"codec_type":"subtitle","codec_name":"subrip"}],"format":{"duration":"1.0"}}'
        else
          printf '%s\n' '{"streams":[{"index":0,"codec_type":"video","codec_name":"h264","pix_fmt":"yuv420p","disposition":{"attached_pic":0}}],"format":{"duration":"1.0"}}'
        fi
      BASH
      with_fake_tools do
        write_executable(File.join(@root, 'bin', 'ffprobe'), ffprobe)

        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264',
                                      '--limit', '1', @dir]).run).to eq(0)
        end.to output(/Converted: 1 files/).to_stdout
      end

      packets = File.readlines(packet_log).join
      expect(packets).to include('keep.mkv')
      expect(packets).not_to include('other.mkv')
      expect(packets).not_to include('skip.mkv')
    end

    it 'rejects report paths inside protected Photos libraries and packages' do
      write_file('clip.mkv')
      configured_library = File.join(@root, 'library')
      photos_library = File.join(@dir, 'Library.photoslibrary')
      package = File.join(@dir, 'Ideas.band')
      [configured_library, photos_library, package].each { |path| FileUtils.mkdir_p(path) }
      cases = [
        [['--photos-library', configured_library], File.join(configured_library, 'report.json'),
         /protected Photos library/],
        [[], File.join(photos_library, 'report.json'), /protected Photos library/],
        [[], File.join(package, 'report.json'), /protected project package/]
      ]

      with_fake_tools do
        cases.each do |extra, report, pattern|
          args = ['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264',
                  *extra, '--report', report, @dir]
          expect { expect(described_class.new(args).run).to eq(1) }
            .to output(pattern).to_stderr
          expect(File.exist?(report)).to be(false)
        end
      end
    end

    it 'converts a video using the ffmpeg tools on PATH' do
      source = write_file('clip.mkv')
      target = File.join(@dir, 'clip.mp4')

      with_fake_tools do
        expect { expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264', @dir]).run).to eq(0) }
          .to output(/Converted: 1 files/).to_stdout
      end

      expect(File.exist?(source)).to be(false)
      expect(Dir.children(File.join(@root, 'trash'))).to include('clip.mkv')
      expect(File.size(target)).to eq(10)
      expect(Dir.glob(File.join(@dir, '.mc-*.tmp*'))).to be_empty
    end

    it 'returns nonzero for planning failures during a dry run' do
      source = write_file('clip.mkv')
      skip = MediaCompressor::Skip.new(source: source, reason: :planning_failed, message: 'planning exploded')
      allow_any_instance_of(MediaCompressor::Planner).to receive(:plan).and_return([[], [skip]])

      expect { expect(described_class.new([@dir]).run).to eq(1) }
        .to output(/planning exploded/).to_stderr
    end

    it 'records probe failures as failures and exits nonzero' do
      write_file('clip.mkv')
      report = File.join(@root, 'report.json')
      with_fake_tools do
        write_executable(File.join(@root, 'bin', 'ffprobe'),
                         "#!/usr/bin/env bash
echo 'probe exploded' >&2
exit 1
")
        expect do
          expect(described_class.new(['--apply', '--only', 'video', '--report', report, @dir]).run).to eq(1)
        end.to output(/probe exploded/).to_stderr
      end

      entries = JSON.parse(File.read(report))
      expect(entries.length).to eq(1)
      expect(entries.first).to include(
        'status' => 'failed',
        'kind' => 'probe_failed',
        'source' => File.join(@dir, 'clip.mkv')
      )
      expect(entries.first['message']).to include('probe exploded')
    end

    it 'excludes an existing report from directory-discovered inputs' do
      write_file('clip.mkv')
      report = File.join(@dir, 'report.json')
      with_fake_tools do
        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264',
                                      '--report', report, @dir]).run).to eq(0)
        end.to output(/Converted: 1 files/).to_stdout
        write_file('second.mkv')
        expect do
          expect(described_class.new(['--apply', '--reencode', '--only', 'video', '--video-codec', 'h264',
                                      '--report', report, @dir]).run).to eq(0)
        end.to output(/Converted: 1 files/).to_stdout
      end

      entries = JSON.parse(File.read(report))
      expect(entries.length).to eq(2)
      expect(entries.map { |entry| entry['source'] }).to include(File.join(@dir, 'second.mkv'))
      expect(entries.map { |entry| entry['source'] }).not_to include(report)
    end

    it 'rejects report paths supplied directly or aliasing input files' do
      source = write_file('photo.jpg')
      hard_source = write_file('hard.jpg')
      report = File.join(@root, 'report.json')
      hard_report = File.join(@root, 'hard-report.json')
      File.link(hard_source, hard_report)

      with_fake_tools do
        expect do
          expect(described_class.new(['--apply', '--only', 'video', '--video-codec', 'h264',
                                      '--report', report], stdin: StringIO.new("#{report}\n")).run).to eq(1)
        end.to output(/Report path conflicts/).to_stderr
        expect { expect(described_class.new(['--apply', '--only', 'image', '--report', source, @dir]).run).to eq(1) }
          .to output(/Report path conflicts/).to_stderr
        expect { expect(described_class.new(['--apply', '--only', 'image', '--report', hard_report, @dir]).run).to eq(1) }
          .to output(/Report path conflicts/).to_stderr
      end

      expect(File.exist?(report)).to be(false)
      expect(File.read(source)).to eq('x' * 100)
      expect(File.read(hard_source)).to eq('x' * 100)
    end

    it 'rejects report paths aliasing converted destinations' do
      source = write_file('photo.jpg')
      target = File.join(@dir, 'photo.heic')
      dangling = File.join(@root, 'dangling-report.json')
      File.symlink(target, dangling)
      allow(MediaCompressor::Paths).to receive(:case_insensitive_directory?).and_return(true)

      with_fake_tools do
        [File.join(@dir, 'PHOTO.HEIC'), dangling, target].each do |report|
          expect { expect(described_class.new(['--apply', '--only', 'image', '--report', report, @dir]).run).to eq(1) }
            .to output(/Report path conflicts/).to_stderr
        end
      end

      expect(File.exist?(source)).to be(true)
      expect(File.exist?(target)).to be(false)
    end
  end

  def write_fake_tools(bin)
    ffprobe = <<~'BASH'
      #!/usr/bin/env bash
      cat <<'JSON'
      {"streams":[{"codec_type":"video","codec_name":"h264","pix_fmt":"yuv420p","disposition":{"attached_pic":0},"duration":"10.0"},{"codec_type":"audio","codec_name":"aac","sample_rate":"48000","channels":2,"duration":"10.0"}],"format":{"duration":"10.0"}}
      JSON
    BASH
    ffmpeg = <<~'BASH'
      #!/usr/bin/env bash
      for last; do :; done
      head -c 10 /dev/zero > "$last"
    BASH
    exiftool = <<~'BASH'
      #!/usr/bin/env bash
      exit 0
    BASH
    sips = <<~'BASH'
      #!/usr/bin/env bash
      exit 0
    BASH
    trash_dir = File.join(@root, 'trash')
    trash = <<~BASH
      #!/usr/bin/env bash
      mkdir -p #{Shellwords.escape(trash_dir)}
      for file in "$@"; do
        mv "$file" #{Shellwords.escape(trash_dir)}/
      done
    BASH
    write_executable(File.join(bin, 'ffprobe'), ffprobe)
    write_executable(File.join(bin, 'ffmpeg'), ffmpeg)
    write_executable(File.join(bin, 'exiftool'), exiftool)
    write_executable(File.join(bin, 'sips'), sips)
    write_executable(File.join(bin, 'trash'), trash)
  end
end
