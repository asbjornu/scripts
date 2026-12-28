# frozen_string_literal: true

RSpec.describe 'new-finder-window.applescript', :macos do
  let(:script) { File.expand_path('../new-finder-window.applescript', __dir__) }

  def macos?
    RbConfig::CONFIG['host_os'].match?(/darwin/)
  end

  it 'compiles with osacompile' do
    skip 'osacompile is only available on macOS' unless macos?

    Dir.mktmpdir('finder') do |dir|
      output = File.join(dir, 'new-finder-window.scpt')
      _stdout, stderr, status = Open3.capture3('osacompile', '-o', output, script)

      expect(status).to be_success, stderr
      expect(File.exist?(output)).to be(true)
    end
  end

  it 'opens the home folder in Finder' do
    source = File.read(script)

    expect(source).to include('tell application "Finder"')
    expect(source).to include('open (path to home folder)')
  end
end
