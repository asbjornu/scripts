#!/usr/bin/env ruby
# frozen_string_literal: true

require_relative 'lib/media_compressor'

exit MediaCompressor::CLI.new(ARGV).run
