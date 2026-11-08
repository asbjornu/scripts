# frozen_string_literal: true

RSpec.describe MediaCompressor::WavRepair do
  def chunk(type, data)
    padding = data.bytesize.odd? ? "\0".b : ''.b
    type.b + [data.bytesize].pack('V') + data + padding
  end

  def wav_bytes(data: "\x01\x02\x03\x04".b, trailing: ''.b)
    fmt = [1, 1, 44_100, 88_200, 2, 16].pack('vvVVvv')
    body = "WAVE#{chunk('fmt ', fmt)}#{chunk('data', data)}#{trailing}"
    "RIFF#{[body.bytesize].pack('V')}#{body}".b
  end

  around do |example|
    Dir.mktmpdir('mc-wav-repair') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'rewraps WAV files with malformed trailing chunks and cleans up temporary copies' do
    path = File.join(@dir, 'broken.wav')
    bytes = wav_bytes(trailing: "LIST\x00\x00\x00\x00".b)
    File.binwrite(path, bytes)
    repaired_path = nil
    content = described_class.with_source(path) do |source|
      repaired_path = source
      File.binread(source)
    end

    expect(repaired_path).not_to eq(path)
    expect(content).to eq(wav_bytes)
    expect(content.bytesize).to eq(bytes.bytesize - 8)
    expect(File.exist?(repaired_path)).to be(false)
  end

  it 'probes malformed trailing chunks through a repaired temporary copy' do
    media = File.join(@dir, 'broken.wav')
    File.binwrite(media, wav_bytes(trailing: "LIST\x00\x00\x00\x00".b))
    ffprobe = File.join(@dir, 'ffprobe')
    script = <<~BASH
      #!/usr/bin/env bash
      for last; do :; done
      case "$last" in
        *mc-wav-*) ;;
        *) echo 'Invalid data found when processing input' >&2; exit 1 ;;
      esac
      cat <<'JSON'
      {"streams":[{"codec_type":"audio","codec_name":"pcm_s16le","sample_rate":"44100","channels":1,"duration":"1.0"}],"format":{"duration":"1.0"}}
      JSON
    BASH
    write_executable(ffprobe, script)
    probe = MediaCompressor::Probe.new(ffprobe, nil)

    expect(probe.audio(media)[:duration]).to eq(1.0)
  end

  it 'does not repair undersized LIST chunks followed by metadata chunks' do
    path = File.join(@dir, 'metadata.wav')
    trailing = "LIST\x00\x00\x00\x00".b + chunk('JUNK', 'later metadata'.b)
    File.binwrite(path, wav_bytes(trailing: trailing))

    expect(described_class.repair(path)).to be_nil
  end

  it 'cleans up partial copies when copying is interrupted' do
    path = File.join(@dir, 'interrupted.wav')
    File.binwrite(path, wav_bytes(trailing: "LIST\x00\x00\x00\x00".b))
    allow(Dir).to receive(:tmpdir).and_return(@dir)
    allow(IO).to receive(:copy_stream) do |_input, output, _length, _offset|
      output.write('partial')
      raise Interrupt
    end

    expect { described_class.repair(path) }.to raise_error(Interrupt)
    expect(Dir.glob(File.join(@dir, 'mc-wav-*'))).to be_empty
  end

  it 'creates repaired copies inside ACL-cleared private directories on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?
    require 'etc'

    exposed = File.join(@dir, 'exposed')
    Dir.mkdir(exposed)
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read,file_inherit,directory_inherit", exposed))
      .to be(true)
    allow(Dir).to receive(:tmpdir).and_return(exposed)
    path = File.join(@dir, 'private-copy.wav')
    File.binwrite(path, wav_bytes(trailing: "LIST\x00\x00\x00\x00".b))

    described_class.with_source(path) do |repaired|
      expect(MediaCompressor::MacAcl.acl(File.dirname(repaired))).to be_nil
      expect(MediaCompressor::MacAcl.acl(repaired)).to be_nil
    end
  end

  it 'leaves valid and truncated-data WAV files untouched' do
    valid = File.join(@dir, 'valid.wav')
    File.binwrite(valid, wav_bytes)
    expect(described_class.repair(valid)).to be_nil
    expect { |block| described_class.with_source(valid, &block) }.to yield_with_args(valid)

    truncated = File.join(@dir, 'truncated.wav')
    bad = wav_bytes.sub("data#{[4].pack('V')}") { "data#{[40].pack('V')}" }
    File.binwrite(truncated, bad)
    expect(described_class.repair(truncated)).to be_nil
  end
end
