# frozen_string_literal: true

require 'tmpdir'

RSpec.describe LoveImporter::TrackParser do
  let(:library_xml) do
    <<~PLIST
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0">
        <dict>
          <key>Major Version</key>
          <integer>1</integer>
          <key>Tracks</key>
          <dict>
            <key>1</key>
            <dict>
              <key>Track ID</key>
              <integer>1</integer>
              <key>Name</key>
              <string>Loved Song</string>
              <key>Artist</key>
              <string>Artist A</string>
              <key>Album</key>
              <string>Album A</string>
              <key>Loved</key>
              <true/>
              <key>Location</key>
              <string>file:///tmp/Loved%20Song.mp3</string>
            </dict>
            <key>2</key>
            <dict>
              <key>Track ID</key>
              <integer>2</integer>
              <key>Name</key>
              <string>Unloved Song</string>
              <key>Artist</key>
              <string>Artist B</string>
              <key>Album</key>
              <string>Album B</string>
              <key>Location</key>
              <string>file:///tmp/Unloved%20Song.mp3</string>
            </dict>
          </dict>
        </dict>
      </plist>
    PLIST
  end

  around do |example|
    Dir.mktmpdir('love-importer') do |dir|
      @library = File.join(dir, 'iTunes Music Library.xml')
      File.write(@library, library_xml)
      example.run
    end
  end

  it 'parses the library with plist and yields only loved tracks' do
    tracks = []
    described_class.parse(@library) { |track| tracks << track }

    expect(tracks.length).to eq(1)
    expect(tracks.first).to be_a(LoveImporter::Track)
    expect(tracks.first.id).to eq(1)
    expect(tracks.first.name).to eq('Loved Song')
    expect(tracks.first.artist).to eq('Artist A')
    expect(tracks.first.album).to eq('Album A')
    expect(tracks.first.location).to eq('file:///tmp/Loved%20Song.mp3')
  end

  it 'rejects a nil path' do
    expect { described_class.parse(nil) }.to raise_error(ArgumentError, 'path cannot be nil')
  end

  it 'rejects a non-string path' do
    expect { described_class.parse(42) }.to raise_error(ArgumentError, '<42> must be a String')
  end

  it 'rejects a path that does not exist' do
    missing = File.join(Dir.tmpdir, 'missing-library.xml')

    expect { described_class.parse(missing) }.to raise_error(ArgumentError, /not found/)
  end
end
