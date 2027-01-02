# frozen_string_literal: true

require 'json'

RSpec.describe MediaCompressor::ReportWriter do
  around do |example|
    Dir.mktmpdir('mc-report') do |dir|
      @dir = dir
      example.run
    end
  end

  let(:plan) do
    MediaCompressor::Plan.new(
      source: '/a/b/clip.mkv', target: '/a/b/clip.mp4', category: :video,
      kind: :video_remux, source_size: 100, in_place: false
    )
  end
  let(:result) do
    MediaCompressor::Result.new(
      plan: plan, status: :converted, target: plan.target,
      source_size: 100, target_size: 50, message: 'done'
    )
  end

  it 'writes the report atomically and leaves no temporary file' do
    report = File.join(@dir, 'report.json')

    described_class.new(report, [result]).write

    expect(JSON.parse(File.read(report)).first['status']).to eq('converted')
    expect(Dir.children(@dir)).to eq(['report.json'])
  end

  it 'clears inherited access-control lists from reports on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?
    require 'etc'

    directory = File.join(@dir, 'exposed')
    Dir.mkdir(directory)
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read,file_inherit,directory_inherit", directory))
      .to be(true)
    report = File.join(directory, 'report.json')

    described_class.new(report, [result]).write

    expect(MediaCompressor::MacAcl.acl(report)).to be_nil
    expect(File.stat(report).mode & 0o777).to eq(0o600)
  end

  it 'replaces a report symlink without modifying its target' do
    victim = File.join(@dir, 'victim.txt')
    report = File.join(@dir, 'report.json')
    File.write(victim, 'protected')
    File.symlink(victim, report)

    described_class.new(report, [result]).write

    expect(File.read(victim)).to eq('protected')
    expect(File.symlink?(report)).to be(false)
    expect(JSON.parse(File.read(report)).first['status']).to eq('converted')
  end

  it 'replaces a hard-linked report path without modifying the original file' do
    victim = File.join(@dir, 'victim.txt')
    report = File.join(@dir, 'report.json')
    File.write(victim, 'protected')
    File.link(victim, report)

    described_class.new(report, [result]).write

    expect(File.read(victim)).to eq('protected')
    expect(File.identical?(victim, report)).to be(false)
    expect(JSON.parse(File.read(report)).first['status']).to eq('converted')
  end
end
