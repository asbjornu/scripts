# frozen_string_literal: true

require 'shellwords'

RSpec.describe MediaCompressor::Encoder do
  def default_options(overrides = {})
    MediaCompressor::Options.new({
      video_codec: 'hevc',
      crf: nil,
      preset: 'medium',
      audio_bitrate: '192k',
      flac_level: 8,
      image_quality: 85,
      verbose: false
    }.merge(overrides))
  end

  def plan(kind = :video_encode)
    MediaCompressor::Plan.new(
      source: File.join(@dir, 'source.mkv'),
      target: File.join(@dir, 'target.mp4'),
      category: :video,
      kind: kind,
      source_size: 100,
      note: 'test',
      in_place: false
    )
  end

  def video_info(overrides = {})
    { video_codec: 'h264', video_streams: 1, audio_codecs: %w[aac], audio_streams: 1, subtitles: 0, duration: 10.0 }.merge(overrides)
  end

  def audio_info(overrides = {})
    { audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100, channels: 2, duration: 10.0 }.merge(overrides)
  end

  around do |example|
    Dir.mktmpdir('mc-encoder') do |dir|
      @dir = dir
      @args_file = File.join(dir, 'args')
      @exiftool_args_file = File.join(dir, 'exiftool_args')
      @source = File.join(dir, 'source.mkv')
      File.write(@source, 'source')
      example.run
    end
  end

  def executable(name, body)
    path = File.join(@dir, name)
    write_executable(path, "#!/usr/bin/env bash\n#{body}")
    path
  end

  def fake_ffmpeg(size: 10, fail: false)
    body = if fail
             "echo 'encode failed' >&2\nexit 1\n"
           else
             <<~BASH
               printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
               for last; do :; done
               head -c #{size} /dev/zero > "$last"
             BASH
           end
    executable('ffmpeg', body)
  end

  def fake_sips(fail: false)
    body = if fail
             "echo 'sips failed' >&2\nexit 1\n"
           else
             <<~BASH
               printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
               for last; do :; done
               printf 'heic' > "$last"
             BASH
           end
    executable('sips', body)
  end

  def fake_exiftool(fail: false, creation_time: nil)
    body = if fail
             "echo 'exiftool failed' >&2\nexit 1\n"
           else
             <<~BASH
               printf '%s\\n' "$@" > #{Shellwords.escape(@exiftool_args_file)}
               if [[ "$*" == *"-s3"* && -n #{Shellwords.escape(creation_time.to_s)} ]]; then
                 printf '%s\\n' #{Shellwords.escape(creation_time.to_s)}
               fi
               exit 0
             BASH
           end
    executable('exiftool', body)
  end

  def encoded_args
    File.readlines(@args_file, chomp: true)
  end

  def exiftool_args
    File.readlines(@exiftool_args_file, chomp: true)
  end

  def encoder(probe, ffmpeg: fake_ffmpeg, sips: fake_sips, exiftool: fake_exiftool, options: default_options)
    paths = { ffmpeg: ffmpeg, sips: sips, exiftool: exiftool }
    described_class.new(options, probe, paths, log: nil)
  end

  describe '#encode' do
    it 'encodes video with libx265 and copies compatible audio' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')

      encoder(probe).encode(plan(:video_encode), temp)

      args = encoded_args
      expect(args).to include('-xerror', '-err_detect', 'explode')
      expect(args).to include('-map', '0:V:0', '-map', '0:a?')
      expect(args).to include('-c:v', 'libx265', '-crf', '24', '-preset', 'medium', '-tag:v', 'hvc1')
      expect(args).to include('-pix_fmt', 'yuv420p')
      expect(args).to include('-c:a:0', 'copy')
      expect(args).to include('-map_metadata', '0', '-movflags', '+faststart+use_metadata_tags')
      expect(exiftool_args).to eq(['-overwrite_original', '-Keys:CreationTime=', '-m', temp])
      expect(File.exist?(temp)).to be(true)
    end

    it 'uses a 10-bit 4:2:0 pixel format for 10-bit HEVC sources' do
      probe = instance_double(
        MediaCompressor::Probe,
        video: video_info(video_pix_fmts: ['yuv422p10le'])
      )
      temp = File.join(@dir, 'output.mp4')

      encoder(probe).encode(plan(:video_encode), temp)

      expect(encoded_args).to include('-pix_fmt', 'yuv420p10le')
    end

    it 'rejects high-bit-depth sources for H.264 output before encoding' do
      probe = instance_double(
        MediaCompressor::Probe,
        video: video_info(video_pix_fmts: ['yuv422p10le'])
      )
      temp = File.join(@dir, 'output.mp4')
      target_encoder = encoder(probe, options: default_options(video_codec: 'h264'))

      expect { target_encoder.encode(plan(:video_encode), temp) }
        .to raise_error(MediaCompressor::CommandError, /bit depth/)
      expect(File.exist?(@args_file)).to be(false)
    end

    it 'rejects HEVC sources deeper than 10-bit' do
      probe = instance_double(
        MediaCompressor::Probe,
        video: video_info(video_pix_fmts: ['yuv444p12le'])
      )
      temp = File.join(@dir, 'output.mp4')

      expect { encoder(probe).encode(plan(:video_encode), temp) }
        .to raise_error(MediaCompressor::CommandError, /bit depth/)
    end

    it 'preserves source-supplied Keys:CreationTime metadata' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')

      encoder(probe, exiftool: fake_exiftool(creation_time: '2020:01:02 03:04:05+00:00'))
        .encode(plan(:video_encode), temp)

      expect(exiftool_args).to eq(['-s3', '-Keys:CreationTime', @source])
    end

    it 'remuxes video with copy when the codec is already efficient' do
      probe = instance_double(MediaCompressor::Probe, video: video_info(video_codec: 'hevc'))
      temp = File.join(@dir, 'output.mp4')

      encoder(probe).encode(plan(:video_remux), temp)

      args = encoded_args
      expect(args).to include('-c:v', 'copy', '-tag:v', 'hvc1')
      expect(args).to include('-c:a:0', 'copy')
    end

    it 'preserves lossless and copies compatible audio per stream' do
      probe = instance_double(
        MediaCompressor::Probe,
        video: video_info(audio_codecs: %w[aac flac vorbis], audio_streams: 3)
      )
      temp = File.join(@dir, 'output.mp4')

      encoder(probe, options: default_options(audio_bitrate: '256k')).encode(plan(:video_encode), temp)

      args = encoded_args
      expect(args).to include('-c:a:0', 'copy')
      expect(args).to include('-c:a:1', 'alac')
      expect(args).to include('-c:a:2', 'aac', '-b:a:2', '256k')
    end

    it 'encodes audio to FLAC with the configured compression level' do
      probe = instance_double(MediaCompressor::Probe, audio: audio_info)
      temp = File.join(@dir, 'output.flac')

      encoder(probe, options: default_options(flac_level: 5)).encode(
        MediaCompressor::Plan.new(source: @source, target: temp, category: :audio, kind: :audio, source_size: 100),
        temp
      )

      args = encoded_args
      expect(args).to include('-vn', '-c:a', 'flac', '-compression_level', '5')
      expect(args).to include('-map_metadata', '0')
      expect(args).to include('-xerror', '-err_detect', 'explode')
    end

    it 'retries PCM encoding only for a verified trailing incomplete packet' do
      probe = instance_double(
        MediaCompressor::Probe,
        audio: audio_info(audio_codecs: %w[pcm_s24le], channels: 1, audio_bit_depths: [24]),
        audio_packet_sizes: [12_288, 6550]
      )
      temp = File.join(@dir, 'output.flac')
      ffmpeg = executable('ffmpeg-pcm-tail', <<~BASH)
        if printf '%s\\n' "$@" | grep -qx -- '-xerror'; then
          echo '[pcm_s24le @ 0x1] Invalid PCM packet, data has size 1 but at least a size of 3 was expected' >&2
          echo '[aist#0:0/pcm_s24le @ 0x1] [dec:pcm_s24le @ 0x2] Decoding error: Invalid data found when processing input' >&2
          exit 183
        fi
        printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      encoder(probe, ffmpeg: ffmpeg).encode(
        MediaCompressor::Plan.new(source: @source, target: temp, category: :audio, kind: :audio, source_size: 100),
        temp
      )

      expect(encoded_args).to include('-err_detect', 'explode')
      expect(encoded_args).not_to include('-xerror')
    end

    it 'retries PCM encoding when strict mode reports a trailing corrupt input packet' do
      probe = instance_double(
        MediaCompressor::Probe,
        audio: audio_info(audio_codecs: %w[pcm_s24le], channels: 1, audio_bit_depths: [24]),
        audio_packet_sizes: [12_288, 6550]
      )
      temp = File.join(@dir, 'output.flac')
      ffmpeg = executable('ffmpeg-pcm-corrupt', <<~BASH)
        if printf '%s\\n' "$@" | grep -qx -- '-xerror'; then
          echo '[in#0/wav @ 0x1] corrupt input packet in stream 0' >&2
          exit 183
        fi
        echo '[pcm_s24le @ 0x1] Invalid PCM packet, data has size 1 but at least a size of 3 was expected' >&2
        echo '[aist#0:0/pcm_s24le @ 0x1] [dec:pcm_s24le @ 0x2] Decoding error: Invalid data found when processing input' >&2
        printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      encoder(probe, ffmpeg: ffmpeg).encode(
        MediaCompressor::Plan.new(source: @source, target: temp, category: :audio, kind: :audio, source_size: 100),
        temp
      )

      expect(encoded_args).not_to include('-xerror')
      expect(encoded_args).to include('-err_detect', 'explode')
    end

    it 'retries video encoding without strict mode for a trailing corrupt input packet' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')
      ffmpeg = executable('ffmpeg-video-corrupt', <<~BASH)
        if printf '%s\\n' "$@" | grep -qx -- '-xerror'; then
          echo 'out_time_us=10000000'
          echo '[in#0/mpeg @ 0x1] corrupt input packet in stream 0' >&2
          exit 183
        fi
        printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      encoder(probe, ffmpeg: ffmpeg).encode(plan(:video_encode), temp)

      expect(encoded_args).not_to include('-xerror')
      expect(encoded_args).to include('-err_detect', 'explode')
    end

    it 'keeps corrupt input packets fatal when they occur before the end of the video' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')
      counter = File.join(@dir, 'calls')
      ffmpeg = executable('ffmpeg-video-mid-corrupt', <<~BASH)
        echo x >> #{Shellwords.escape(counter)}
        echo 'out_time_us=5000000'
        echo '[in#0/mpeg @ 0x1] corrupt input packet in stream 0' >&2
        exit 183
      BASH

      expect { encoder(probe, ffmpeg: ffmpeg).encode(plan(:video_encode), temp) }
        .to raise_error(MediaCompressor::CommandError, /corrupt input packet/)
      expect(File.readlines(counter).length).to eq(1)
    end

    it 'rejects unexpected diagnostics from a corrupt-packet retry' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')
      ffmpeg = executable('ffmpeg-video-bad-retry', <<~BASH)
        if printf '%s\\n' "$@" | grep -qx -- '-xerror'; then
          echo 'out_time_us=10000000'
          echo '[in#0/mpeg @ 0x1] corrupt input packet in stream 0' >&2
          exit 183
        fi
        echo 'unexpected decoder warning' >&2
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      expect { encoder(probe, ffmpeg: ffmpeg).encode(plan(:video_encode), temp) }
        .to raise_error(MediaCompressor::CommandError, /unexpected decoder warning/)
    end

    it 'does not retry non-monotonic DTS when no audio track will be resampled' do
      probe = instance_double(
        MediaCompressor::Probe,
        video: video_info(audio_codecs: %w[aac], audio_streams: 1)
      )
      temp = File.join(@dir, 'output.mp4')
      counter = File.join(@dir, 'calls')
      ffmpeg = executable('ffmpeg-video-dts-unfixable', <<~BASH)
        echo x >> #{Shellwords.escape(counter)}
        echo '[aost#0:1/aac @ 0x1] Non-monotonic DTS; previous: 7173, current: 6615' >&2
        exit 234
      BASH

      expect { encoder(probe, ffmpeg: ffmpeg).encode(plan(:video_encode), temp) }
        .to raise_error(MediaCompressor::CommandError, /Non-monotonic DTS/)
      expect(File.readlines(counter).length).to eq(1)
    end

    it 'resamples AAC video audio when muxing reports non-monotonic DTS' do
      probe = instance_double(MediaCompressor::Probe, video: video_info(audio_codecs: %w[wmav2]))
      temp = File.join(@dir, 'output.mp4')
      ffmpeg = executable('ffmpeg-video-dts', <<~BASH)
        if ! printf '%s\\n' "$@" | grep -qx -- 'aresample=async=1'; then
          echo '[aost#0:1/aac @ 0x1] Non-monotonic DTS; previous: 7173, current: 6615; Error submitting a packet to the muxer: Invalid argument' >&2
          exit 234
        fi
        printf '%s\\n' "$@" > #{Shellwords.escape(@args_file)}
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      encoder(probe, ffmpeg: ffmpeg).encode(plan(:video_encode), temp)

      expect(encoded_args).to include('-c:a:0', 'aac', '-filter:a:0', 'aresample=async=1')
    end

    it 'keeps decoding errors fatal when the final PCM packet is aligned' do
      probe = instance_double(
        MediaCompressor::Probe,
        audio: audio_info(audio_codecs: %w[pcm_s24le], channels: 1, audio_bit_depths: [24]),
        audio_packet_sizes: [12_288, 12_288]
      )
      temp = File.join(@dir, 'output.flac')
      ffmpeg = executable('ffmpeg-pcm-error', <<~BASH)
        echo '[pcm_s24le @ 0x1] Invalid PCM packet, data has size 1 but at least a size of 3 was expected' >&2
        exit 183
      BASH

      expect do
        encoder(probe, ffmpeg: ffmpeg).encode(
          MediaCompressor::Plan.new(source: @source, target: temp, category: :audio, kind: :audio, source_size: 100),
          temp
        )
      end.to raise_error(MediaCompressor::CommandError, /Invalid PCM packet/)
    end

    it 'rejects unexpected stderr from a retried PCM encode' do
      probe = instance_double(
        MediaCompressor::Probe,
        audio: audio_info(audio_codecs: %w[pcm_s24le], channels: 1, audio_bit_depths: [24]),
        audio_packet_sizes: [12_288, 6550]
      )
      temp = File.join(@dir, 'output.flac')
      ffmpeg = executable('ffmpeg-pcm-stderr', <<~BASH)
        if printf '%s\\n' "$@" | grep -qx -- '-xerror'; then
          echo '[pcm_s24le @ 0x1] Invalid PCM packet, data has size 1 but at least a size of 3 was expected' >&2
          exit 183
        fi
        echo '[pcm_s24le @ 0x1] Invalid PCM packet, data has size 1 but at least a size of 3 was expected' >&2
        echo 'unexpected decoding problem' >&2
        for last; do :; done
        head -c 10 /dev/zero > "$last"
      BASH

      expect do
        encoder(probe, ffmpeg: ffmpeg).encode(
          MediaCompressor::Plan.new(source: @source, target: temp, category: :audio, kind: :audio, source_size: 100),
          temp
        )
      end.to raise_error(MediaCompressor::CommandError, /unexpected decoding problem/)
    end

    it 'converts images with sips using the configured quality' do
      probe = instance_double(MediaCompressor::Probe)
      temp = File.join(@dir, 'output.heic')

      encoder(probe, options: default_options(image_quality: 90)).encode(
        MediaCompressor::Plan.new(source: @source, target: temp, category: :image, kind: :image, source_size: 100),
        temp
      )

      expect(encoded_args).to eq(
        ['-s', 'format', 'heic', '-s', 'formatOptions', '90', @source, '--out', temp]
      )
      expect(exiftool_args).to eq(
        ['-overwrite_original', '-TagsFromFile', @source, '-all:all', '-unsafe', '-m', temp]
      )
      expect(File.exist?(temp)).to be(true)
    end

    it 'raises CommandError when the encoder fails' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')

      expect { encoder(probe, ffmpeg: fake_ffmpeg(fail: true)).encode(plan, temp) }
        .to raise_error(MediaCompressor::CommandError, 'ffmpeg failed: encode failed')
    end

    it 'raises CommandError when metadata copying fails' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')

      expect { encoder(probe, exiftool: fake_exiftool(fail: true)).encode(plan, temp) }
        .to raise_error(MediaCompressor::CommandError, 'exiftool failed: exiftool failed')
    end

    it 'prints the shell escaped command in verbose mode' do
      probe = instance_double(MediaCompressor::Probe, video: video_info)
      temp = File.join(@dir, 'output.mp4')

      expect { encoder(probe, options: default_options(verbose: true)).encode(plan, temp) }
        .to output(/ffmpeg -hide_banner -loglevel error/).to_stdout
    end
  end
end
