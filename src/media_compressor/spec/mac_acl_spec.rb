# frozen_string_literal: true

require 'etc'

RSpec.describe MediaCompressor::MacAcl do
  around do |example|
    Dir.mktmpdir('mc-acl') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'captures and restores access-control lists on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?

    source = File.join(@dir, 'source')
    target = File.join(@dir, 'target')
    File.write(source, 'source')
    File.write(target, 'target')
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read", source)).to be(true)
    acl = described_class.acl(source)

    expect(acl).to include('allow:read')
    expect(described_class.set_acl(target, acl)).to be(true)
    expect(described_class.acl(target)).to eq(acl)
  end

  it 'clears access-control lists on macOS', :macos do
    skip 'access-control lists require macOS' unless macos?

    file = File.join(@dir, 'file')
    File.write(file, 'content')
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read", file)).to be(true)

    expect(described_class.clear(file)).to be(true)
    expect(described_class.acl(file)).to be_nil
  end

  it 'propagates permission errors reading access-control lists', :macos do
    skip 'access-control lists require macOS' unless macos?

    locked = File.join(@dir, 'locked')
    file = File.join(locked, 'file')
    Dir.mkdir(locked)
    File.write(file, 'content')
    File.chmod(0o000, locked)

    expect { described_class.acl(file) }.to raise_error(Errno::EACCES)
  ensure
    File.chmod(0o700, locked) if locked && File.exist?(locked)
  end

  it 'gives the ACL length buffer a Ruby free finalizer', :macos do
    skip 'access-control lists require macOS' unless macos?

    file = File.join(@dir, 'file')
    File.write(file, 'content')
    user = Etc.getpwuid(Process.uid).name
    expect(system('/bin/chmod', '+a', "user:#{user} allow read", file)).to be(true)
    allow(Fiddle::Pointer).to receive(:malloc).and_call_original

    described_class.acl(file)

    expect(Fiddle::Pointer).to have_received(:malloc).with(
      Fiddle::SIZEOF_LONG, Fiddle::RUBY_FREE
    )
  end

  it 'raises for a missing file', :macos do
    skip 'access-control lists require macOS' unless macos?

    expect { described_class.acl(File.join(@dir, 'missing')) }.to raise_error(Errno::ENOENT)
  end
end
