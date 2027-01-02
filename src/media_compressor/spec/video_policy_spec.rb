# frozen_string_literal: true

RSpec.describe MediaCompressor::VideoPolicy do
  def options(overrides = {})
    MediaCompressor::Options.new({ video_codec: 'hevc', reencode: false }.merge(overrides))
  end

  def info(overrides = {})
    {
      video_codec: 'h264',
      video_streams: 1,
      audio_codecs: %w[aac],
      audio_streams: 1,
      subtitles: 0,
      duration: 10.0
    }.merge(overrides)
  end

  def decision(path = 'clip.mkv', overrides: {}, options_overrides: {})
    described_class.new(options(options_overrides), path).decide(info(overrides))
  end

  it 'skips unsupported stream layouts and attached media' do
    cases = [
      [{ video_codec: nil }, 'no video stream'],
      [{ video_streams: 2 }, 'multiple video streams'],
      [{ subtitles: 1 }, 'subtitle streams are not preserved'],
      [{ unsupported_streams: 1 }, 'attachment or data streams are not preserved'],
      [{ attached_pictures: 1 }, 'attached pictures are not preserved'],
      [{ audio_codecs: [nil] }, 'audio codec is not supported']
    ]

    cases.each do |overrides, message|
      expect(decision(overrides: overrides).skip).to eq(message)
    end
  end

  it 'skips unsupported audio codecs and lossless depths' do
    cases = [
      ['clip.mkv', { audio_codecs: %w[pcm_s64le] }, { reencode: true }],
      ['clip.mkv', { audio_codecs: %w[dts-hd-ma], audio_bit_depths: [32] }, { video_codec: 'h264' }],
      ['clip.mkv', { audio_codecs: %w[pcm_s32le], audio_bit_depths: [32] }, { video_codec: 'h264' }],
      ['clip.mkv', { audio_codecs: %w[pcm_f32le] }, { reencode: true }]
    ]
    messages = [
      '64-bit PCM audio cannot be stored losslessly in MP4',
      'lossless audio bit depth cannot be preserved by ALAC',
      'lossless audio bit depth cannot be preserved by ALAC',
      'floating-point PCM audio cannot be stored losslessly in MP4'
    ]

    cases.each_with_index do |(path, overrides, options_overrides), index|
      expect(decision(path, overrides: overrides, options_overrides: options_overrides).skip).to eq(messages[index])
    end
  end

  it 'skips transparent video and unsupported HEVC bit depths' do
    transparent = 'transparent video cannot be preserved by lossy MP4 encoding'
    alpha = decision(
      'clip.mov',
      overrides: { video_codec: 'prores', video_pix_fmts: ['yuva444p10le'], video_alpha: true },
      options_overrides: { video_codec: 'h264' }
    )
    paletted = decision('clip.mov', overrides: { video_codec: 'prores', video_pix_fmts: ['pal8'], video_alpha: false })
    deep = decision('clip.mov', overrides: { video_codec: 'prores', video_pix_fmts: ['yuv444p12le'] })

    expect(alpha.skip).to eq(transparent)
    expect(paletted.skip).to eq(transparent)
    expect(deep.skip).to eq('video bit depth cannot be preserved by Apple-compatible HEVC 4:2:0 output')
  end

  it 'skips high-bit-depth inputs for H.264 output' do
    deep = decision(
      'clip.mov',
      overrides: { video_codec: 'prores', video_pix_fmts: ['yuv422p10le'] },
      options_overrides: { video_codec: 'h264' }
    )
    shallow = decision(
      'clip.mov',
      overrides: { video_codec: 'prores', video_pix_fmts: ['yuv422p'] },
      options_overrides: { video_codec: 'h264' }
    )

    expect(deep.skip).to include('bit depth')
    expect(shallow.kind).to eq(:video_encode)
  end

  it 'remuxes H.264 and describes per-stream target audio' do
    remuxed = decision(overrides: { audio_codecs: %w[pcm_s16le], audio_bit_depths: [16] })
    mixed = decision(overrides: { audio_codecs: %w[aac flac], audio_streams: 2, audio_bit_depths: [16, 16] },
                     options_overrides: { video_codec: 'h264' })

    expect(remuxed.kind).to eq(:video_remux)
    expect(remuxed.note).to include('H.264/PCM_S16LE -> H.264/ALAC')
    expect(mixed.note).to include('H.264/AAC+FLAC -> H.264/AAC+ALAC')
  end

  it 'skips efficient codecs with compatible audio regardless of container' do
    %w[clip.mp4 clip.m4v clip.mov clip.mkv].each do |path|
      expect(decision(path, overrides: { video_codec: 'hevc' }).skip)
        .to eq('HEVC with compatible audio is already efficient')
      expect(decision(path).skip).to eq('H.264 video is already compressed')
    end
    expect(decision('clip.m4v', overrides: { audio_codecs: [] }).skip).to eq('H.264 video is already compressed')
  end

  it 'still encodes compressed H.264 and HEVC files when --reencode is given' do
    [
      ['clip.mp4', {}],
      ['clip.m4v', { audio_codecs: [] }],
      ['clip.mp4', { video_codec: 'hevc' }]
    ].each do |path, overrides|
      expect(decision(path, overrides: overrides, options_overrides: { reencode: true }).kind).to eq(:video_encode)
    end
  end

  it 'skips H.264 when targeting H.264 with compatible audio' do
    expect(decision('clip.mp4', options_overrides: { video_codec: 'h264' }).skip).to eq('video is already H.264')
  end
end
