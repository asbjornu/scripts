# frozen_string_literal: true

RSpec.describe MediaCompressor::MacMetadata do
  around do |example|
    Dir.mktmpdir('mc-mac-metadata') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'raises the native error when xattr restoration fails', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    expect { described_class.set_xattrs(File.join(@dir, 'missing'), [['com.example.mc-test', 'value']]) }
      .to raise_error(Errno::ENOENT)
  end

  it 'raises the native error when listing extended attributes fails', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    expect { described_class.xattr_names(File.join(@dir, 'missing')) }
      .to raise_error(Errno::ENOENT)
  end

  it 'raises the native error when reading an extended attribute fails', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    expect { described_class.xattr_value(File.join(@dir, 'missing'), 'com.example.mc-test') }
      .to raise_error(Errno::ENOENT)
  end

  it 'raises the native error when birth time restoration fails', :macos do
    skip 'extended attributes wrapper requires macOS' unless macos?

    expect { described_class.set_birthtime(File.join(@dir, 'missing'), Time.now) }
      .to raise_error(Errno::ENOENT)
  end
end
