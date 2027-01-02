# frozen_string_literal: true

require 'json'
require 'shellwords'

RSpec.describe MediaCompressor::Probe do
  let(:video_json) do
    JSON.generate(
      streams: [
        { codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 },
          avg_frame_rate: '25/1', duration: '12.5' },
        { codec_type: 'audio', codec_name: 'aac', sample_rate: '48000', channels: 2,
          channel_layout: 'stereo', duration: '12.5', bits_per_raw_sample: '16' }
      ],
      format: { duration: '12.5' }
    )
  end

  let(:audio_json) do
    JSON.generate(
      streams: [
        { codec_type: 'audio', codec_name: 'flac', sample_rate: '44100', channels: 2,
          channel_layout: 'stereo', duration: '3.25', bits_per_raw_sample: '16' }
      ],
      format: { duration: '3.25' }
    )
  end

  around do |example|
    Dir.mktmpdir('mc-probe') do |dir|
      @dir = dir
      @media = File.join(dir, 'media.mkv')
      File.write(@media, 'media')
      example.run
    end
  end

  def ffprobe(json, counter: nil, fail: false)
    path = File.join(@dir, 'ffprobe')
    script = +"#!/usr/bin/env bash\n"
    script << "echo x >> #{Shellwords.escape(counter)}\n" if counter
    script << if fail
                "echo 'probe failed' >&2\nexit 1\n"
              else
                "cat <<'JSON'\n#{json}\nJSON\n"
              end
    write_executable(path, script)
    path
  end

  def sips(output, fail: false)
    path = File.join(@dir, 'sips')
    script = if fail
               "#!/usr/bin/env bash\necho 'sips failed' >&2\nexit 1\n"
             else
               "#!/usr/bin/env bash\ncat <<'TXT'\n#{output}\nTXT\n"
             end
    write_executable(path, script)
    path
  end

  describe '#video' do
    it 'parses ffprobe JSON into stream and duration data' do
      probe = described_class.new(ffprobe(video_json), nil)

      expect(probe.video(@media)).to eq(
        video_codec: 'h264',
        video_streams: 1,
        audio_codecs: %w[aac],
        audio_profiles: [nil],
        audio_streams: 1,
        subtitles: 0,
        attached_pictures: 0,
        unsupported_streams: 0,
        duration: 12.5,
        video_durations: [12.5],
        audio_durations: [12.5],
        video_frame_durations: [0.04],
        audio_sample_rates: [48_000],
        audio_channels: [2],
        audio_channel_layouts: ['stereo'],
        audio_bit_depths: [16],
        video_pix_fmts: [nil],
        video_alpha: false
      )
    end

    it 'reports video transparency from alpha_mode tags and pixel formats' do
      webm = JSON.generate(
        streams: [
          { codec_type: 'video', codec_name: 'vp9', disposition: { attached_pic: 0 },
            pix_fmt: 'yuv420p', tags: { 'ALPHA_MODE' => '1' }, duration: '5.0' }
        ],
        format: { duration: '5.0' }
      )
      prores = JSON.generate(
        streams: [
          { codec_type: 'video', codec_name: 'prores', disposition: { attached_pic: 0 },
            pix_fmt: 'yuva444p10le', duration: '5.0' }
        ],
        format: { duration: '5.0' }
      )

      expect(described_class.new(ffprobe(webm), nil).video(@media))
        .to include(video_pix_fmts: ['yuv420p'], video_alpha: true)
      expect(described_class.new(ffprobe(prores), nil).video(@media))
        .to include(video_pix_fmts: ['yuva444p10le'], video_alpha: true)
    end

    it 'maps DTS-HD Master Audio profiles to a lossless codec' do
      json = JSON.generate(
        streams: [
          { codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 },
            pix_fmt: 'yuv420p', duration: '5.0' },
          { codec_type: 'audio', codec_name: 'dts', profile: 'DTS-HD MA',
            sample_rate: '48000', channels: 6, duration: '5.0', bits_per_raw_sample: '24' }
        ],
        format: { duration: '5.0' }
      )
      probe = described_class.new(ffprobe(json), nil)

      expect(probe.video(@media)).to include(
        audio_codecs: ['dts-hd-ma'], audio_profiles: ['DTS-HD MA'], audio_bit_depths: [24]
      )
    end

    it 'caches repeated probes and invalidates them when the source changes' do
      counter = File.join(@dir, 'count')
      probe = described_class.new(ffprobe(video_json, counter: counter), nil)

      2.times { probe.video(@media) }
      expect(File.readlines(counter).length).to eq(1)

      File.write(@media, 'changed media')
      probe.video(@media)
      expect(File.readlines(counter).length).to eq(2)
    end

    it 'uses packet timings when stream durations are unavailable' do
      path = File.join(@dir, 'ffprobe-packets')
      json = JSON.generate(
        streams: [
          { index: 0, codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 } },
          { index: 1, codec_type: 'audio', codec_name: 'aac', sample_rate: '48000', channels: 2 }
        ],
        format: { duration: '12.5' }
      )
      script = <<~BASH
        #!/usr/bin/env bash
        if [[ "$*" == *"packet=stream_index"* ]]; then
          printf '0,0.0,0.0,0.5\n0,0.5,0.5,0.5\n0,1.0,1.0,0.5\n1,0.0,0.0,1.5\n'
        else
          cat <<'JSON'
        #{json}
        JSON
        fi
      BASH
      write_executable(path, script)
      probe = described_class.new(path, nil)

      expect(probe.video(@media)[:video_durations]).to eq([1.5])
      expect(probe.video(@media)[:audio_durations]).to eq([1.5])
    end

    it 'ignores attached picture streams' do
      json = JSON.generate(
        streams: [
          { codec_type: 'video', codec_name: 'mjpeg', disposition: { attached_pic: 1 }, duration: '1' },
          { codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 }, duration: '1' }
        ],
        format: { duration: '1' }
      )
      probe = described_class.new(ffprobe(json), nil)

      expect(probe.video(@media)[:video_streams]).to eq(1)
      expect(probe.video(@media)[:video_codec]).to eq('h264')
      expect(probe.video(@media)[:attached_pictures]).to eq(1)
    end

    it 'defers packet duration scanning when requested' do
      log = File.join(@dir, 'ffprobe-calls')
      json = JSON.generate(
        streams: [
          { index: 0, codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 } },
          { index: 1, codec_type: 'audio', codec_name: 'aac', sample_rate: '48000', channels: 2 }
        ],
        format: { duration: '12.5' }
      )
      script = <<~BASH
        #!/usr/bin/env bash
        if [[ "$*" == *"packet=stream_index"* ]]; then
          echo packet >> #{Shellwords.escape(log)}
          printf '0,0.0,0.0,0.5\n0,0.5,0.5,0.5\n1,0.0,0.0,1.5\n'
        else
          cat <<'JSON'
        #{json}
        JSON
        fi
      BASH
      write_executable(File.join(@dir, 'ffprobe-deferred'), script)
      probe = described_class.new(File.join(@dir, 'ffprobe-deferred'), nil)

      metadata = probe.video(@media, scan_packets: false)

      expect(metadata[:video_durations]).to eq([nil])
      expect(File.exist?(log)).to be(false)
      expect(probe.video(@media)[:video_durations]).to eq([1.0])
      expect(File.read(log)).to include('packet')
    end

    it 'raises ProbeError for unusable, failing, or invalid ffprobe output' do
      missing_duration = JSON.generate(
        streams: [{ index: 0, codec_type: 'video', codec_name: 'h264', disposition: { attached_pic: 0 } }],
        format: { duration: '10.0' }
      )
      expect { described_class.new(ffprobe(missing_duration), nil).video(@media) }
        .to raise_error(MediaCompressor::ProbeError, /duration/)
      expect { described_class.new(ffprobe(video_json, fail: true), nil).video(@media) }
        .to raise_error(MediaCompressor::ProbeError, 'probe failed')
      expect { described_class.new(ffprobe('not json'), nil).video(@media) }
        .to raise_error(MediaCompressor::ProbeError, /Could not parse/)
    end

    it 'classifies invalid media content as unsupported' do
      path = File.join(@dir, 'ffprobe-invalid-media')
      write_executable(path, "#!/usr/bin/env bash\necho \"$0: Invalid data found when processing input\" >&2\nexit 1\n")
      probe = described_class.new(path, nil)

      expect { probe.video(@media) }
        .to raise_error(MediaCompressor::UnsupportedMediaError, /Invalid data found/)
    end

    it 'scrubs invalid stderr bytes when ffprobe fails' do
      script = File.join(@dir, 'ffprobe-invalid-stderr')
      write_executable(script, "#!/usr/bin/env bash\nprintf '\\377probe failed' >&2\nexit 1\n")
      probe = described_class.new(script, nil)
      error = nil

      begin
        probe.video(@media)
      rescue MediaCompressor::ProbeError => e
        error = e
      end

      expect(error.message.valid_encoding?).to be(true)
      expect(error.message).to include('probe failed')
    end

    it 'tolerates duplicate metadata keys emitted by ffprobe' do
      json = '{"streams":[{"codec_type":"video","codec_name":"h264",' \
             '"disposition":{"attached_pic":0},"duration":"5.0"}],' \
             '"format":{"duration":"5.0","tags":{"date":"a","date":"b",' \
             '"title":"first","title":"second","encoder":"x","encoder":"y"}}}'
      probe = described_class.new(ffprobe(json), nil)

      expect(probe.video(@media)[:duration]).to eq(5.0)
    end
  end

  describe '#audio' do
    it 'uses packet spans instead of DURATION tags for streams with start offsets' do
      path = File.join(@dir, 'ffprobe-offset')
      json = JSON.generate(
        streams: [
          { index: 0, codec_type: 'audio', codec_name: 'aac', sample_rate: '48000',
            channels: 2, tags: { DURATION: '0:02:00.000000000' } }
        ],
        format: { duration: '120.0' }
      )
      script = <<~BASH
        #!/usr/bin/env bash
        if [[ "$*" == *"packet=stream_index"* ]]; then
          printf '0,60.0,60.0,60.0\n'
        else
          cat <<'JSON'
        #{json}
        JSON
        fi
      BASH
      write_executable(path, script)
      probe = described_class.new(path, nil)

      expect(probe.audio(@media)[:audio_durations]).to eq([60.0])
    end

    it 'counts video and subtitle streams as unsupported for audio conversion' do
      json = JSON.generate(
        streams: [
          { codec_type: 'audio', codec_name: 'aac', sample_rate: '48000', channels: 2, duration: '3.0' },
          { codec_type: 'video', codec_name: 'h264' },
          { codec_type: 'subtitle', codec_name: 'subrip' }
        ],
        format: { duration: '3.0' }
      )

      probe = described_class.new(ffprobe(json), nil)

      expect(probe.audio(@media)[:unsupported_streams]).to eq(2)
    end

    it 'streams large packet output while draining stderr' do
      path = File.join(@dir, 'ffprobe-large')
      json = JSON.generate(
        streams: [{ index: 0, codec_type: 'audio', codec_name: 'aac', sample_rate: '48000', channels: 2 }],
        format: { duration: '1000.0' }
      )
      script = <<~BASH
        #!/usr/bin/env bash
        if [[ "$*" == *"packet=stream_index"* ]]; then
          awk 'BEGIN { for (i=0;i<5000;i++) printf "0,%.3f,%.3f,0.2\\n", i*0.2, i*0.2 }'
          yes 'ffprobe warning' | head -c 200000 >&2
        else
          cat <<'JSON'
        #{json}
        JSON
        fi
      BASH
      write_executable(path, script)
      probe = described_class.new(path, nil)

      expect(probe.audio(@media)[:audio_durations].first).to be_within(0.01).of(1000.0)
    end

    it 'parses audio stream details' do
      probe = described_class.new(ffprobe(audio_json), nil)

      expect(probe.audio(@media)).to eq(
        audio_codecs: %w[flac],
        audio_profiles: [nil],
        audio_streams: 1,
        sample_rate: 44_100,
        channels: 2,
        channel_layout: 'stereo',
        duration: 3.25,
        attached_pictures: 0,
        unsupported_streams: 0,
        audio_durations: [3.25],
        audio_sample_rates: [44_100],
        audio_bit_depths: [16]
      )
    end

    it 'reads decoded audio sample counts and selected track packet durations' do
      path = File.join(@dir, 'ffprobe-audio-analysis')
      script = <<~BASH
        #!/usr/bin/env bash
        if [[ "$*" == *"frame=nb_samples"* ]]; then
          printf '1024\\n2048\\n'
        elif [[ "$*" == *"packet=stream_index"* ]]; then
          printf '0,0.0,0.0,1.5\\n0,1.5,1.5,0.5\\n'
        else
          cat <<'JSON'
        #{audio_json}
        JSON
        fi
      BASH
      write_executable(path, script)
      probe = described_class.new(path, nil)

      expect(probe.audio_sample_count(@media, 0)).to eq(3072)
      expect(probe.track_packet_duration(@media, :audio, 0)).to be_within(0.001).of(2.0)
    end

    it 'reads audio packet sizes' do
      json = '{"packets":[{"size":"12288"},{"size":"6550"}]}'
      probe = described_class.new(ffprobe(json), nil)

      expect(probe.audio_packet_sizes(@media)).to eq([12_288, 6550])
    end
  end

  describe '#image' do
    it 'parses sips output' do
      output = "  format: jpeg\n  pixelWidth: 800\n  pixelHeight: 600\n  hasAlpha: no"
      probe = described_class.new(nil, sips(output))

      expect(probe.image(@media)).to eq(format: 'jpeg', width: 800, height: 600, alpha: 'no')
    end

    it 'raises ProbeError when sips fails' do
      probe = described_class.new(nil, sips('', fail: true))

      expect { probe.image(@media) }.to raise_error(MediaCompressor::ProbeError, 'sips failed')
    end
  end
end
