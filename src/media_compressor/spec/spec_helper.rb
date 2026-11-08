# frozen_string_literal: true

require 'bundler/setup'
require 'rbconfig'
require 'stringio'
require 'tmpdir'
require_relative '../lib/media_compressor'

# Helpers shared by the media compressor specs.
module SpecHelpers
  def write_executable(path, content)
    File.write(path, content)
    File.chmod(0o755, path)
  end

  def png_chunk(type, data = '')
    "#{[data.bytesize].pack('N')}#{type}#{data}#{"\x00" * 4}".b
  end

  def macos?
    RbConfig::CONFIG['host_os'].match?(/darwin/)
  end

  def capture_stderr
    original = $stderr
    $stderr = StringIO.new
    yield
    $stderr.string
  ensure
    $stderr = original
  end
end

RSpec.configure do |config|
  config.expect_with :rspec do |expectations|
    expectations.include_chain_clauses_in_custom_matcher_descriptions = true
  end

  config.mock_with :rspec do |mocks|
    mocks.verify_partial_doubles = true
  end

  config.include SpecHelpers
end
