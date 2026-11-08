# frozen_string_literal: true

module MediaCompressor
  # Determines whether a path's format is excluded before planning.
  class PlanPrecheck
    def initialize(options)
      @options = options
    end

    def reject(path, category)
      return skip(path, :unsupported, "unsupported format #{File.extname(path)}") if category.nil?
      return skip(path, :raw, 'RAW image; left untouched to preserve raw data') if category == :raw
      return skip(path, :already_compressed, 'already in a compressed format') if category == :compressed
      return skip(path, :not_selected, 'category not selected with --only') unless @options.only.include?(category)

      nil
    end

    private

    def skip(path, reason, message)
      Skip.new(source: path, reason: reason, message: message)
    end
  end
end
