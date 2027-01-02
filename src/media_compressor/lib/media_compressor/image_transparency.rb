# frozen_string_literal: true

require_relative 'png_transparency'

module MediaCompressor
  # Decides whether an image's reported alpha channel carries real transparency.
  module ImageTransparency
    module_function

    def unused_alpha?(path, format)
      return false unless format.to_s.casecmp('png').zero?

      PngTransparency.fully_opaque?(path)
    end
  end
end
