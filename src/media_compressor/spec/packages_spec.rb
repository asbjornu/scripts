# frozen_string_literal: true

require 'fileutils'

RSpec.describe MediaCompressor::Packages do
  around do |example|
    Dir.mktmpdir('mc-packages') do |dir|
      @dir = dir
      example.run
    end
  end

  before do
    allow(described_class).to receive(:macos?).and_return(true)
  end

  it 'checks extensionless directories natively and protects failed or non-package queries' do
    package = File.join(@dir, 'Package')
    unknown = File.join(@dir, 'Unknown')
    normal = File.join(@dir, 'Normal')
    [package, unknown, normal].each { |path| FileUtils.mkdir_p(path) }
    results = { package => true, unknown => nil, normal => false }
    allow(described_class).to receive(:macos_package?) { |path| results.fetch(path) }

    expect(described_class.package_directory?(package)).to be(true)
    expect(described_class.package_directory?(unknown)).to be(true)
    expect(described_class.package_directory?(normal)).to be(false)
  end

  it 'does not query native package status for known extensions' do
    expect(described_class).not_to receive(:macos_package?)

    expect(described_class.package_directory?(File.join(@dir, 'Project.band'))).to be(true)
  end
end

RSpec.describe MediaCompressor::NativePackageChecker do
  it 'reports native checker initialization failures explicitly' do
    allow(Fiddle).to receive(:dlopen).and_raise(Fiddle::DLError, 'AppKit unavailable')
    checker = described_class.new

    expect(checker).not_to be_ready
    expect { checker.ensure_ready! }
      .to raise_error(MediaCompressor::CommandError, /AppKit unavailable/)
  end
end
