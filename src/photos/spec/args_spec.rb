# frozen_string_literal: true

require 'stringio'
require 'tmpdir'

RSpec.describe Dater::Args do
  def run_args(*argv)
    original = ARGV.dup
    ARGV.replace(argv)
    stdout = StringIO.new
    original_stdout = $stdout
    $stdout = stdout

    result = nil
    begin
      result = described_class.parse
    rescue SystemExit => e
      result = e.status
    ensure
      $stdout = original_stdout
      ARGV.replace(original)
    end

    [result, stdout.string]
  end

  around do |example|
    Dir.mktmpdir('dater') do |dir|
      @dir = dir
      example.run
    end
  end

  it 'returns the expanded path for an existing directory' do
    result, = run_args(@dir)

    expect(result).to eq(File.expand_path(@dir))
  end

  it 'expands relative paths' do
    Dir.chdir(File.dirname(@dir)) do
      result, = run_args(File.basename(@dir))

      expect(File.realpath(result)).to eq(File.realpath(@dir))
    end
  end

  it 'rejects a directory that does not exist' do
    missing = File.join(@dir, 'missing')
    result, output = run_args(missing)

    expect(result).to eq(1)
    expect(output).to include("The directory <#{missing}> does not exist!")
  end

  it 'exits with an error when no path is given' do
    result, output = run_args

    expect(result).to eq(1)
    expect(output).to include('Usage:')
  end

  it 'accepts --help and exits with an error status' do
    result, output = run_args('--help')

    expect(result).to eq(1)
    expect(output).to include('Usage:')
  end

  it 'rejects more than one positional argument' do
    result, output = run_args(@dir, @dir)

    expect(result).to eq(1)
    expect(output).to include('Usage:')
  end
end
