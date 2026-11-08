# frozen_string_literal: true

RSpec.describe MediaCompressor::SourceState do
  around do |example|
    Dir.mktmpdir('mc-source-state') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'uses lstat so symlink replacements have distinct target signatures' do
    file = File.join(@dir, 'output.heic')
    link = File.join(@dir, 'output-link.heic')
    File.write(file, 'content')
    File.symlink(file, link)

    expect(described_class.target_signature(link)).not_to eq(described_class.target_signature(file))
  end
end
