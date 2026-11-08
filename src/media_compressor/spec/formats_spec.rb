# frozen_string_literal: true

RSpec.describe MediaCompressor::Formats do
  describe '.category' do
    it 'classifies video, audio, image, raw and compressed extensions' do
      expect(described_class.category('clip.MKV')).to eq(:video)
      expect(described_class.category('sound.WAV')).to eq(:audio)
      expect(described_class.category('photo.jpeg')).to eq(:image)
      expect(described_class.category('negative.CR2')).to eq(:raw)
      expect(described_class.category('archive.flac')).to eq(:compressed)
      expect(described_class.category('notes.txt')).to be_nil
    end
  end

  describe '.audio_mode' do
    it 'returns none for no audio, copies supported codecs, and falls back to AAC' do
      expect(described_class.audio_mode([])).to eq(:none)
      expect(described_class.audio_mode(%w[aac ac3])).to eq(:copy)
      expect(described_class.audio_mode(%w[vorbis])).to eq(:aac)
    end

    it 'uses ALAC for lossless codecs' do
      %w[flac pcm_s16le wmalossless wavpack tta dts-hd-ma ape ralf mp4als].each do |codec|
        expect(described_class.audio_mode([codec])).to eq(:alac)
      end
    end

    it 'rejects floating-point and 64-bit PCM as lossless sources' do
      expect(described_class.float_pcm?('pcm_f32le')).to be(true)
      expect(described_class.pcm64?('pcm_s64le')).to be(true)
      expect(described_class.lossless_audio_codec?('pcm_f32le')).to be(false)
      expect(described_class.lossless_audio_codec?('pcm_s64le')).to be(false)
      expect(described_class.lossless_audio_codec?('pcm_s32le')).to be(true)
    end

    it 'handles mixed audio streams independently' do
      expect(described_class.audio_mode(%w[aac flac])).to eq(:mixed)
      expect(described_class.audio_output_codecs(%w[aac flac pcm_s16le vorbis])).to eq(%w[aac alac alac aac])
    end
  end

  describe 'pixel formats' do
    it 'recognizes alpha-bearing and paletted pixel formats' do
      %w[ayuv64le vuya pal8 yuva420p rgba64le gbrap16le].each do |fmt|
        expect(MediaCompressor::VideoPixelFormats.transparent_pix_fmt?(fmt)).to be(true)
      end
      expect(MediaCompressor::VideoPixelFormats.transparent_pix_fmt?('yuv420p')).to be(false)
    end

    it 'selects Apple-compatible HEVC pixel formats by bit depth' do
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['yuv444p'])).to eq('yuv420p')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['yuv422p10le'])).to eq('yuv420p10le')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['yuv444p12le'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['nv12'])).to eq('yuv420p')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['nv20le'])).to eq('yuv420p10le')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['p410le'])).to eq('yuv420p10le')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['rgb48le'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['gbrpf32le'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['grayf32le'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['grayf32be'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['rgbf32le'])).to be_nil
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['xv30le'])).to eq('yuv420p10le')
      expect(MediaCompressor::VideoPixelFormats.hevc_pix_fmt(['xv36le'])).to be_nil
    end

    it 'uses component depths for named pixel formats' do
      expect(MediaCompressor::VideoPixelFormats.depth('rgb48le')).to eq(16)
      expect(MediaCompressor::VideoPixelFormats.depth('gbrpf32le')).to eq(32)
      expect(MediaCompressor::VideoPixelFormats.depth('rgbf32le')).to eq(32)
      expect(MediaCompressor::VideoPixelFormats.depth('grayf32le')).to eq(32)
      expect(MediaCompressor::VideoPixelFormats.depth('grayf32be')).to eq(32)
      expect(MediaCompressor::VideoPixelFormats.depth('xv30le')).to eq(10)
      expect(MediaCompressor::VideoPixelFormats.depth('xv36le')).to eq(12)
      expect(MediaCompressor::VideoPixelFormats.depth('nv12')).to eq(8)
      expect(MediaCompressor::VideoPixelFormats.depth('nv16')).to eq(8)
      expect(MediaCompressor::VideoPixelFormats.depth('nv20le')).to eq(10)
      expect(MediaCompressor::VideoPixelFormats.depth('p410le')).to eq(10)
    end
  end

  describe '.human_size' do
    it 'formats bytes, kilobytes and megabytes' do
      expect(described_class.human_size(10)).to eq('10 B')
      expect(described_class.human_size(2048)).to eq('2.0 KB')
      expect(described_class.human_size(3 * 1024 * 1024)).to eq('3.0 MB')
    end
  end

  describe '.savings_percent' do
    it 'calculates the percentage saved and handles an empty source' do
      expect(described_class.savings_percent(100, 25)).to eq(75.0)
      expect(described_class.savings_percent(0, 10)).to eq(0.0)
    end
  end
end
