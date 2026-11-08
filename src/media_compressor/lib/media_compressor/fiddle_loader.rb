# frozen_string_literal: true

module MediaCompressor
  # Loads Fiddle without making RubyGems scan every unrelated installed gem.
  module FiddleLoader
    module_function

    def require_fiddle
      return if defined?(::Fiddle)

      activate_fiddle_gem
      require 'fiddle'
    end

    def activate_fiddle_gem
      return unless defined?(Gem)

      gem 'fiddle'
    rescue LoadError
      nil
    end
  end
end
