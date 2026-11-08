# frozen_string_literal: true

module MediaCompressor
  # Raised when a media file cannot be inspected.
  class ProbeError < StandardError; end

  # Raised when a file's contents are not supported media.
  class UnsupportedMediaError < StandardError; end
end
