# frozen_string_literal: true

require 'stringio'

RSpec.describe LoveImporter::Args do
  def run_args(*argv)
    original = ARGV.dup
    ARGV.replace(argv)
    stdout = StringIO.new
    original_stdout = $stdout
    $stdout = stdout

    status = nil
    begin
      described_class.parse { |args| status = args }
    rescue SystemExit => e
      status = e.status
    ensure
      $stdout = original_stdout
      ARGV.replace(original)
    end

    [status, stdout.string]
  end

  it 'yields the import command and path for a valid invocation' do
    status, = run_args('import', '/tmp/iTunes Music Library.xml')

    expect(status).to eq(command: :import, path: '/tmp/iTunes Music Library.xml')
  end

  it 'accepts --help and exits with an error status' do
    status, output = run_args('--help')

    expect(status).to eq(1)
    expect(output).to include('Usage:')
  end

  it 'exits with an error when no arguments are given' do
    status, output = run_args

    expect(status).to eq(1)
    expect(output).to include('Usage:')
  end

  it 'exits with an error for an unknown command' do
    status, output = run_args('destroy', '/tmp/iTunes Music Library.xml')

    expect(status).to eq(1)
    expect(output).to include('Usage:')
  end
end
