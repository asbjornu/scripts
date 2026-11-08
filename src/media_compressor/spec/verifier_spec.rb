# frozen_string_literal: true

RSpec.describe MediaCompressor::Verifier do
  let(:probe) { instance_double(MediaCompressor::Probe) }
  let(:verifier) { described_class.new(MediaCompressor::Options.new(video_codec: 'hevc'), probe) }

  def video_info(overrides = {})
    {
      video_codec: 'h264', video_streams: 1, audio_codecs: %w[aac],
      audio_streams: 1, audio_bit_depths: [16], subtitles: 0, duration: 10.0
    }.merge(overrides)
  end

  def verify(source, output)
    allow(probe).to receive(:video).with('source.mkv').and_return(source)
    allow(probe).to receive(:video).with('temp.mp4').and_return(output)
    plan = MediaCompressor::Plan.new(
      source: 'source.mkv', target: 'target.mp4', category: :video,
      kind: :video_remux, source_size: 100
    )
    verifier.verify(plan, 'temp.mp4')
  end

  def verify_encoded_video(source, output)
    allow(probe).to receive(:video).with('source.mkv').and_return(source)
    allow(probe).to receive(:video).with('temp.mp4').and_return(output)
    plan = MediaCompressor::Plan.new(
      source: 'source.mkv', target: 'target.mp4', category: :video,
      kind: :video_encode, source_size: 100
    )
    verifier.verify(plan, 'temp.mp4')
  end

  def audio_info(overrides = {})
    {
      audio_codecs: %w[pcm_s16le], audio_streams: 1, sample_rate: 44_100,
      channels: 2, channel_layout: 'stereo', audio_durations: [10.0],
      audio_bit_depths: [16], duration: 10.0
    }.merge(overrides)
  end

  def audio_output(overrides = {})
    audio_info({ audio_codecs: %w[flac] }.merge(overrides))
  end

  def verify_audio(source, output)
    allow(probe).to receive(:audio).with('source.wav').and_return(source)
    allow(probe).to receive(:audio).with('temp.flac').and_return(output)
    plan = MediaCompressor::Plan.new(
      source: 'source.wav', target: 'target.flac', category: :audio,
      kind: :audio, source_size: 100
    )
    verifier.verify(plan, 'temp.flac')
  end

  it 'rejects missing output durations and unavailable source durations' do
    expect { verify(video_info, video_info(duration: 0.0)) }
      .to raise_error(MediaCompressor::VerificationError, /duration missing/)
    expect { verify(video_info(duration: 0.0), video_info(duration: 0.0)) }
      .to raise_error(MediaCompressor::VerificationError, /duration unavailable for source/)
  end

  it 'accepts matching codecs and sub-frame duration differences' do
    source = video_info(video_durations: [10.0], audio_durations: [10.0],
                        video_frame_durations: [1.0 / 30], audio_sample_rates: [48_000])
    output = video_info(video_durations: [9.96], audio_durations: [10.0],
                        video_frame_durations: [1.0 / 30], audio_sample_rates: [48_000])

    expect { verify(video_info, video_info) }.not_to raise_error
    expect { verify(source, output) }.not_to raise_error
  end

  it 'rejects video output that loses transparency' do
    source = video_info(video_alpha: true, video_pix_fmts: ['yuva444p10le'])
    output = video_info(video_alpha: false, video_pix_fmts: ['yuv420p'])

    expect { verify(source, output) }
      .to raise_error(MediaCompressor::VerificationError, /transparency/)
  end

  it 'rejects truncated video tracks and caps tolerance relative to short sources' do
    source = video_info(duration: 120.0, video_durations: [60.0], audio_durations: [120.0])
    output = video_info(duration: 120.0, video_durations: [10.0], audio_durations: [120.0])
    expect { verify(source, output) }
      .to raise_error(MediaCompressor::VerificationError, /video track 1 duration changed/)

    short_source = video_info(duration: 0.8, video_durations: [0.8], audio_durations: [0.8],
                              video_frame_durations: [1.0 / 30], audio_sample_rates: [48_000])
    short_output = video_info(duration: 0.75, video_durations: [0.75], audio_durations: [0.8],
                              video_frame_durations: [1.0 / 30], audio_sample_rates: [48_000])
    expect { verify(short_source, short_output) }
      .to raise_error(MediaCompressor::VerificationError, /video track 1 duration changed/)
  end

  describe 'image verification' do
    let(:plan) do
      MediaCompressor::Plan.new(
        source: 'source.png', target: 'target.heic', category: :image,
        kind: :image, source_size: 100
      )
    end

    def image_info(alpha)
      { format: 'heic', width: 100, height: 100, alpha: alpha }
    end

    it 'rejects an output that lost source transparency' do
      allow(probe).to receive(:image).with('source.png').and_return(image_info('yes'))
      allow(probe).to receive(:image).with('temp.heic').and_return(image_info('no'))

      expect { verifier.verify(plan, 'temp.heic') }
        .to raise_error(MediaCompressor::VerificationError, /transparency/)
    end

    it 'accepts preserved transparency and unused opaque PNG alpha' do
      allow(probe).to receive(:image).with('source.png').and_return(image_info('yes'))
      allow(probe).to receive(:image).with('temp.heic').and_return(image_info('yes'))
      expect { verifier.verify(plan, 'temp.heic') }.not_to raise_error

      allow(probe).to receive(:image).with('source.png')
                                     .and_return(image_info('yes').merge(format: 'png'))
      allow(probe).to receive(:image).with('temp.heic').and_return(image_info('no'))
      allow(MediaCompressor::ImageTransparency).to receive(:unused_alpha?)
        .with('source.png', 'png').and_return(true)
      expect { verifier.verify(plan, 'temp.heic') }.not_to raise_error
    end
  end

  it 'expects lossless audio streams and DTS-HD MA to become ALAC' do
    source = video_info(audio_codecs: %w[aac flac], audio_streams: 2, audio_bit_depths: [16, 16])

    expect { verify(source, video_info(audio_codecs: %w[aac aac], audio_streams: 2, audio_bit_depths: [16, 16])) }
      .to raise_error(MediaCompressor::VerificationError, /expected audio streams/)
    expect { verify(source, video_info(audio_codecs: %w[aac alac], audio_streams: 2, audio_bit_depths: [16, 16])) }
      .not_to raise_error

    dts = video_info(audio_codecs: %w[dts-hd-ma], audio_bit_depths: [24])
    expect { verify(dts, video_info(audio_codecs: %w[aac], audio_bit_depths: [24])) }
      .to raise_error(MediaCompressor::VerificationError, /expected audio streams/)
    expect { verify(dts, video_info(audio_codecs: %w[alac], audio_bit_depths: [24])) }
      .not_to raise_error
  end

  it 'validates encoded video pixel formats and bit depths' do
    h264_verifier = described_class.new(MediaCompressor::Options.new(video_codec: 'h264'), probe)
    allow(probe).to receive(:video).with('source.mkv').and_return(video_info(video_pix_fmts: ['yuvj422p']))
    allow(probe).to receive(:video).with('temp.mp4').and_return(video_info(video_pix_fmts: ['yuvj420p']))
    plan = MediaCompressor::Plan.new(
      source: 'source.mkv', target: 'target.mp4', category: :video,
      kind: :video_encode, source_size: 100
    )
    expect { h264_verifier.verify(plan, 'temp.mp4') }.not_to raise_error

    allow(probe).to receive(:video).with('source.mkv').and_return(video_info(video_pix_fmts: ['yuv422p10le']))
    allow(probe).to receive(:video).with('temp.mp4').and_return(video_info(video_pix_fmts: ['yuv420p']))
    expect { h264_verifier.verify(plan, 'temp.mp4') }
      .to raise_error(MediaCompressor::VerificationError, /bit depth/)

    source = video_info(video_pix_fmts: ['yuv422p10le'])
    expect { verify_encoded_video(source, video_info(video_codec: 'hevc', video_pix_fmts: ['yuv444p10le'])) }
      .to raise_error(MediaCompressor::VerificationError, /pixel format/)
    expect { verify_encoded_video(video_info(video_pix_fmts: ['yuv420p']), video_info(video_codec: 'hevc')) }
      .to raise_error(MediaCompressor::VerificationError, /pixel format/)
    expect { verify_encoded_video(source, video_info(video_codec: 'hevc', video_pix_fmts: ['yuv420p10le'])) }
      .not_to raise_error
  end

  it 'rejects changed video audio sample rates and channel layouts' do
    expect { verify(video_info(audio_sample_rates: [48_000]), video_info(audio_sample_rates: [44_100])) }
      .to raise_error(MediaCompressor::VerificationError, /sample rate changed/)

    source = video_info(audio_channels: [2], audio_channel_layouts: ['stereo'])
    mono = video_info(audio_channels: [1], audio_channel_layouts: ['stereo'])
    downmixed = video_info(audio_channels: [2], audio_channel_layouts: ['mono'])
    expect { verify(source, mono) }
      .to raise_error(MediaCompressor::VerificationError, /channel count changed/)
    expect { verify(source, downmixed) }
      .to raise_error(MediaCompressor::VerificationError, /channel layout changed/)
  end

  it 'handles omitted video audio channel layouts' do
    source = video_info(audio_channels: [2], audio_channel_layouts: [nil])
    output = video_info(audio_channels: [2], audio_channel_layouts: ['stereo'])
    expect { verify(source, output) }.not_to raise_error

    known = video_info(audio_channels: [2], audio_channel_layouts: ['stereo'])
    omitted = video_info(audio_channels: [2], audio_channel_layouts: [nil])
    expect { verify(known, omitted) }
      .to raise_error(MediaCompressor::VerificationError, /channel layout/)
  end

  it 'falls back to packet durations when container metadata disagrees' do
    allow(probe).to receive(:track_packet_duration).with('source.wav', :audio, 0).and_return(10.6764)

    expect do
      verify_audio(audio_info(audio_durations: [10.767574]), audio_output(audio_durations: [10.676417]))
    end.not_to raise_error
  end

  it 'falls back to decoded audio sample counts for video audio durations' do
    source = video_info(audio_codecs: %w[wmav2], audio_sample_rates: [44_100],
                        audio_durations: [75.575], video_durations: [75.108])
    output = video_info(audio_codecs: %w[aac], audio_sample_rates: [44_100],
                        audio_durations: [75.162993], video_durations: [75.108])
    allow(probe).to receive(:track_packet_duration) do |path, kind, index|
      { ['source.mkv', :audio, 0] => 75.324,
        ['temp.mp4', :audio, 0] => 75.163 }[[path, kind, index]]
    end
    allow(probe).to receive(:audio_sample_count) do |path, index|
      { ['source.mkv', 0] => 3_313_664, ['temp.mp4', 0] => 3_314_688 }[[path, index]]
    end

    expect { verify(source, output) }.not_to raise_error
  end

  it 'checks ALAC bit-depth preservation' do
    flac = video_info(audio_codecs: %w[flac], audio_bit_depths: [24])
    alac16 = video_info(audio_codecs: %w[alac], audio_bit_depths: [16])
    alac24 = video_info(audio_codecs: %w[alac], audio_bit_depths: [24])
    expect { verify(flac, alac16) }
      .to raise_error(MediaCompressor::VerificationError, /precision lost/)
    expect { verify(video_info(audio_codecs: %w[pcm_s32le], audio_bit_depths: [32]), alac24) }
      .to raise_error(MediaCompressor::VerificationError, /exceeds ALAC precision/)
    expect { verify(flac, alac24) }.not_to raise_error
  end

  describe 'audio verification' do
    it 'requires matching FLAC audio output' do
      expect { verify_audio(audio_info, audio_info(audio_codecs: %w[flac])) }.not_to raise_error
      expect { verify_audio(audio_info, audio_info(audio_codecs: %w[pcm_s16le])) }
        .to raise_error(MediaCompressor::VerificationError, /FLAC/)
    end

    it 'rejects changed sample rates or channel counts' do
      source = audio_info

      expect { verify_audio(source, audio_output(sample_rate: 48_000)) }
        .to raise_error(MediaCompressor::VerificationError, /sample rate or channel count/)
      expect { verify_audio(source, audio_output(channels: 1)) }
        .to raise_error(MediaCompressor::VerificationError, /sample rate or channel count/)
    end

    it 'rejects changed channel layouts' do
      source = audio_info(channel_layout: '5.1(side)')
      output = audio_output(channel_layout: '5.1')

      expect { verify_audio(source, output) }
        .to raise_error(MediaCompressor::VerificationError, /channel layout/)
    end

    it 'handles inferred and omitted audio channel layouts' do
      expect { verify_audio(audio_info(channel_layout: nil), audio_output(channel_layout: 'stereo')) }
        .not_to raise_error
      expect { verify_audio(audio_info(channel_layout: 'unknown'), audio_output(channel_layout: 'stereo')) }
        .not_to raise_error
      expect { verify_audio(audio_info(channel_layout: 'stereo'), audio_output(channel_layout: nil)) }
        .to raise_error(MediaCompressor::VerificationError, /channel layout/)
      expect { verify_audio(audio_info(channel_layout: 'stereo'), audio_output(channel_layout: 'unknown')) }
        .to raise_error(MediaCompressor::VerificationError, /channel layout/)
    end

    it 'rejects reduced bit depth and truncated duration' do
      expect { verify_audio(audio_info(audio_bit_depths: [24]), audio_output(audio_bit_depths: [16])) }
        .to raise_error(MediaCompressor::VerificationError, /precision lost/)
      expect { verify_audio(audio_info(audio_durations: [10.0]), audio_output(audio_durations: [5.0])) }
        .to raise_error(MediaCompressor::VerificationError, /audio track 1 duration changed/)
    end
  end
end
