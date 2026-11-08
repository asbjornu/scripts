# frozen_string_literal: true

require 'shellwords'

RSpec.describe MediaCompressor::Trash do
  around do |example|
    Dir.mktmpdir('mc-trash') do |dir|
      @dir = dir
      @bin = File.join(dir, 'bin')
      @trash_dir = File.join(dir, 'trash')
      FileUtils.mkdir_p([@bin, @trash_dir])
      example.run
    end
  end

  def with_path
    original = ENV['PATH']
    ENV['PATH'] = "#{@bin}#{File::PATH_SEPARATOR}#{original}"
    yield
  ensure
    ENV['PATH'] = original
  end

  def fake_trash(script)
    write_executable(File.join(@bin, 'trash'), "#!/usr/bin/env bash\n#{script}")
  end

  it 'moves the file to the Trash with the trash command' do
    source = File.join(@dir, 'clip.jpg')
    File.write(source, 'data')
    fake_trash("mv \"$1\" #{Shellwords.escape(@trash_dir)}/\n")

    with_path { described_class.new.move(source) }

    expect(File.exist?(source)).to be(false)
    expect(File.exist?(File.join(@trash_dir, 'clip.jpg'))).to be(true)
  end

  it 'raises CommandError when the trash command fails' do
    source = File.join(@dir, 'clip.jpg')
    File.write(source, 'data')
    fake_trash("echo 'trash failed' >&2\nexit 1\n")

    expect { with_path { described_class.new.move(source) } }
      .to raise_error(MediaCompressor::CommandError, 'could not move to Trash: trash failed')
  end

  it 'scrubs invalid stderr bytes from failed trash commands' do
    source = File.join(@dir, 'clip.jpg')
    File.write(source, 'data')
    fake_trash("printf '\\377trash failed' >&2\nexit 1\n")
    error = nil

    begin
      with_path { described_class.new.move(source) }
    rescue MediaCompressor::CommandError => e
      error = e
    end

    expect(error.message.valid_encoding?).to be(true)
    expect(error.message).to include('trash failed')
  end
end
