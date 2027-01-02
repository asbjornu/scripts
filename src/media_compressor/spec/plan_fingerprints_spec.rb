# frozen_string_literal: true

RSpec.describe MediaCompressor::PlanFingerprints do
  around do |example|
    Dir.mktmpdir('mc-fingerprints') do |dir|
      @dir = dir
      example.run
    end
  end

  def existing_plan(source, target)
    target_signature, target_plan_signature = MediaCompressor::SourceState.target_signatures(target)
    MediaCompressor::Plan.new(
      source: source, target: target, category: :video, kind: :video_remux,
      source_size: File.size(source), target_signature: target_signature,
      target_plan_signature: target_plan_signature
    )
  end

  it 'fingerprints only selected plans' do
    source = File.join(@dir, 'a.mkv')
    target = File.join(@dir, 'a.mp4')
    other_source = File.join(@dir, 'b.mkv')
    other_target = File.join(@dir, 'b.mp4')
    [source, target, other_source, other_target].each { |path| File.write(path, path) }
    selected = existing_plan(source, target)
    skipped = existing_plan(other_source, other_target)

    described_class.new([selected]).apply

    expect(selected.target_fingerprint).to match(/\A[0-9a-f]{64}\z/)
    expect(skipped.target_fingerprint).to be_nil
  end

  it 'reuses target hashes for in-place plans' do
    path = File.join(@dir, 'clip.mp4')
    File.write(path, 'video')
    plan = existing_plan(path, path)
    plan.source_signature = MediaCompressor::SourceState.signature(path)
    allow(MediaCompressor::Recovery).to receive(:fingerprint_details).and_call_original

    described_class.new([plan]).apply

    expect(plan.source_fingerprint).to eq(plan.target_fingerprint)
    expect(MediaCompressor::Recovery).to have_received(:fingerprint_details).once
  end

  it 'reconciles compressor-owned timestamp ctime changes for in-place plans' do
    path = File.join(@dir, 'clip.mp4')
    File.write(path, 'video')
    plan = existing_plan(path, path)
    plan.source_signature = MediaCompressor::SourceState.signature(path)

    described_class.new([plan]).apply

    expect(plan.source_fingerprint).to eq(plan.target_fingerprint)
    expect(MediaCompressor::SourceState.signature(path)).to eq(plan.source_signature)
  end

  it 'marks a same-size target edit with restored mtime as changed' do
    source = File.join(@dir, 'clip.mkv')
    target = File.join(@dir, 'clip.mp4')
    File.write(source, 'source')
    File.write(target, 'target')
    plan = existing_plan(source, target)
    stat = File.stat(target)
    File.binwrite(target, 'edited')
    File.utime(stat.atime, stat.mtime, target)
    expect(MediaCompressor::SourceState.target_signature(target)).to eq(plan.target_signature)

    described_class.new([plan]).apply

    expect(plan.target_fingerprint).to eq('')
  end

  it 'marks a target changed since planning with an impossible fingerprint' do
    source = File.join(@dir, 'clip.mkv')
    target = File.join(@dir, 'clip.mp4')
    File.write(source, 'source')
    File.write(target, 'target')
    plan = existing_plan(source, target)
    File.write(target, 'changed target')

    described_class.new([plan]).apply

    expect(plan.target_fingerprint).to eq('')
  end

  it 'allows ctime changes explained by volatile target xattrs' do
    source = File.join(@dir, 'clip.mkv')
    target = File.join(@dir, 'clip.mp4')
    File.write(source, 'source')
    File.write(target, 'target')
    plan = existing_plan(source, target)
    plan.target_metadata = MediaCompressor::FileMetadata.new(target)
    stat = File.stat(target)
    File.utime(stat.atime, stat.mtime, target)
    expect(MediaCompressor::SourceState.target_plan_signature(target)).not_to eq(plan.target_plan_signature)
    allow(plan.target_metadata).to receive(:volatile_xattrs_changed?).with(target).and_return(true)

    described_class.new([plan]).apply

    expect(plan.target_fingerprint).to match(/\A[0-9a-f]{64}\z/)
  end

  it 'rejects ctime changes explained by volatile xattrs when nonvolatile metadata differs' do
    source = File.join(@dir, 'clip.mkv')
    target = File.join(@dir, 'clip.mp4')
    File.write(source, 'source')
    File.write(target, 'target')
    plan = existing_plan(source, target)
    plan.target_metadata = MediaCompressor::FileMetadata.new(target)
    stat = File.stat(target)
    File.utime(stat.atime, stat.mtime, target)
    allow(plan.target_metadata).to receive(:volatile_xattrs_changed?).with(target).and_return(true)
    allow(plan.target_metadata).to receive(:matches?).with(target).and_return(false)

    described_class.new([plan]).apply

    expect(plan.target_fingerprint).to eq('')
  end

  it 'wraps target read failures with the target path' do
    source = File.join(@dir, 'clip.mkv')
    target = File.join(@dir, 'clip.mp4')
    File.write(source, 'source')
    File.write(target, 'target')
    plan = existing_plan(source, target)
    allow(MediaCompressor::Recovery).to receive(:fingerprint_details)
      .with(target, preserve_atime: true).and_raise(Errno::EACCES, target)

    expect { described_class.new([plan]).apply }
      .to raise_error(MediaCompressor::CommandError, /could not fingerprint target/)
  end
end
