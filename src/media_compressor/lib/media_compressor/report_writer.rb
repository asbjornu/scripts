# frozen_string_literal: true

require 'json'
require 'securerandom'

module MediaCompressor
  # Writes a machine readable record of the applied conversions.
  class ReportWriter
    def initialize(path, results)
      @path = path
      @results = results
    end

    def write
      directory = File.dirname(@path)
      temp = File.join(directory, ".mc-report-#{Process.pid}-#{SecureRandom.hex(8)}.tmp")
      begin
        File.open(temp, File::WRONLY | File::CREAT | File::EXCL, 0o600) do |file|
          MacAcl.clear(file.path)
          file.write(JSON.pretty_generate(@results.map { |result| serialize(result) }))
          file.flush
          file.fsync
        end
        File.rename(temp, @path)
      ensure
        File.delete(temp) if File.exist?(temp)
      end
    end

    private

    def serialize(result)
      {
        status: result.status,
        category: result.plan.category,
        kind: result.plan.kind,
        source: result.plan.source,
        target: result.target,
        source_bytes: result.source_size,
        target_bytes: result.target_size,
        message: result.message
      }
    end
  end
end
