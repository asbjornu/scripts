# frozen_string_literal: true

module MediaCompressor
  # ANSI color helpers; colors are disabled when output is not a terminal.
  class Style
    CODES = {
      red: 31,
      green: 32,
      yellow: 33,
      blue: 34,
      magenta: 35,
      cyan: 36,
      dim: 2,
      bold: 1
    }.freeze

    def initialize(enabled)
      @enabled = enabled
    end

    def enabled?
      @enabled
    end

    def paint(text, *styles)
      return text unless @enabled && !styles.empty?

      codes = styles.map { |style| CODES.fetch(style) }.join(';')
      "\e[#{codes}m#{text}\e[0m"
    end

    CODES.each_key do |name|
      define_method(name) { |text| paint(text, name) }
    end
  end
end
