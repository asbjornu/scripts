# frozen_string_literal: true

module MediaCompressor
  # Compares audio channel layouts, accounting for containers that omit them.
  module AudioLayout
    module_function

    def same?(source, output)
      source = normalize(source)
      output = normalize(output)
      source == output || source.nil?
    end

    def normalize(layout)
      value = layout.to_s.strip
      return nil if value.empty? || value.casecmp('unknown').zero?

      value
    end
  end
end
