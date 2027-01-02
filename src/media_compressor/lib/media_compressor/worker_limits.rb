# frozen_string_literal: true

require 'etc'

module MediaCompressor
  # Shared automatic worker counts for planning and probe warming.
  module WorkerLimits
    RESERVED_CORES = 2

    module_function

    def automatic
      cores = Etc.nprocessors
      [cores - RESERVED_CORES, 1].max
    rescue StandardError
      1
    end
  end
end
