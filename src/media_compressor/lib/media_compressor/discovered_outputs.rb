# frozen_string_literal: true

module MediaCompressor
  # Resolves discovered converted outputs against viable source plans.
  class DiscoveredOutputs
    CONVERTED_OUTPUT_MESSAGE = 'already a converted output'

    def initialize(options)
      @options = options
    end

    def suppress_results(paths, results)
      Paths.with_case_sensitivity_cache(probe: @options.apply) do
        index, names = destination_index(results.select { |result| result.is_a?(Plan) })
        return results if index.empty?

        results.each_with_index.map do |result, position|
          path = paths[position]
          suppress_result?(index, names, result, path) ? converted_output_skip(path) : result
        end
      end
    end

    def conflict_inputs(paths, skips, discovered)
      return paths unless discovered

      authorized = skips.select { |skip| skip.reason == :already_compressed }.map(&:source)
      paths - authorized
    end

    private

    def destination_index(plans)
      index = {}
      names = {}
      plans.each do |plan|
        source_key = Paths.entry_identity(plan.source)
        target_key = Paths.entry_identity(plan.target)
        next if source_key == target_key

        index[target_key] = true
        names[Paths.normalized_name(File.basename(plan.target), true)] = true
      end
      [index, names]
    end

    def suppress_result?(index, names, result, path)
      return false unless target_candidate?(names, result, path)

      replaced_output?(index, path)
    end

    def target_candidate?(names, result, path)
      if result.is_a?(Skip)
        return false if %i[unsupported raw].include?(result.reason)
        return true if result.reason == :symlink
      end
      names.key?(Paths.normalized_name(File.basename(path), true))
    end

    def replaced_output?(index, path)
      index.key?(Paths.entry_identity(path))
    end

    def converted_output_skip(path)
      Skip.new(source: path, reason: :already_compressed, message: CONVERTED_OUTPUT_MESSAGE)
    end
  end
end
