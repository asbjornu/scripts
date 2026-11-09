# frozen_string_literal: true

RSpec.describe 'export-address-book.applescript', :macos do
  let(:script) { File.expand_path('../export-address-book.applescript', __dir__) }

  def macos?
    RbConfig::CONFIG['host_os'].match?(/darwin/)
  end

  it 'compiles with osacompile' do
    skip 'osacompile is only available on macOS' unless macos?

    Dir.mktmpdir('address-book') do |dir|
      output = File.join(dir, 'export-address-book.scpt')
      _stdout, stderr, status = Open3.capture3('osacompile', '-o', output, script)

      expect(status).to be_success, stderr
      expect(File.exist?(output)).to be(true)
    end
  end

  it 'targets Address Book and exports vCards' do
    source = File.read(script)

    expect(source).to include('tell application "Address Book"')
    expect(source).to include('choose folder')
    expect(source).to include('get vcard of contact')
  end
end
