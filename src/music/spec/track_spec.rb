# frozen_string_literal: true

RSpec.describe LoveImporter::Track do
  it 'maps the iTunes library keys to attributes' do
    track = described_class.new(
      'Track ID' => 7,
      'Name' => 'A Song',
      'Artist' => 'An Artist',
      'Album Artist' => 'An Album Artist',
      'Album' => 'An Album',
      'Genre' => 'A Genre',
      'Kind' => 'MPEG audio file',
      'Location' => 'file:///tmp/A%20Song.mp3',
      'Play Count' => 3
    )

    expect(track.id).to eq(7)
    expect(track.name).to eq('A Song')
    expect(track.artist).to eq('An Artist')
    expect(track.album_artist).to eq('An Album Artist')
    expect(track.album).to eq('An Album')
    expect(track.genre).to eq('A Genre')
    expect(track.kind).to eq('MPEG audio file')
    expect(track.location).to eq('file:///tmp/A%20Song.mp3')
    expect(track.play_count).to eq(3)
  end

  it 'rejects nil' do
    expect { described_class.new(nil) }.to raise_error(ArgumentError, 'track cannot be nil')
  end

  it 'rejects a non-hash' do
    expect { described_class.new('track') }.to raise_error(ArgumentError, 'track must be a Hash')
  end
end
