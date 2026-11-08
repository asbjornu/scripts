# frozen_string_literal: true

module MediaCompressor
  # Prints progress and collects the statistics used by the summary.
  class Reporter
    attr_reader :counts, :skip_counts, :planned_counts, :planned_bytes,
                :source_bytes, :target_bytes, :failures, :style
    attr_writer :total

    def initialize(options, total, style:)
      @options = options
      @total = total
      @style = style
      @lines = StatusLines.new(style)
      @mutex = Mutex.new
      @index = 0
      @counts = Hash.new(0)
      @skip_counts = Hash.new(0)
      @planned_counts = Hash.new(0)
      @planned_bytes = Hash.new(0)
      @source_bytes = 0
      @target_bytes = 0
      @failures = []
      @results = []
    end

    def header
      puts @style.paint('Media compressor', :bold, :cyan)
      puts @lines.input(@options.directory_path)
      print_mode
      puts
    end

    def plan(plan)
      @planned_counts[plan.category] += 1
      @planned_bytes[plan.category] += plan.source_size
      puts @lines.plan(plan, include_reason: @options.probe)
    end

    def skip(skip)
      return record_skip_failure(skip) if %i[probe_failed planning_failed].include?(skip.reason)

      @skip_counts[skip.reason] += 1
      return unless @options.verbose

      puts @lines.skipped(skip.source, skip.message)
    end

    def result(result, index = nil)
      result_messages(result, index).each do |stream, line|
        stream == :stderr ? warn(line) : puts(line)
      end
    end

    def result_messages(result, index = nil)
      @mutex.synchronize do
        @results << result
        @index = index || (@index + 1)
        case result.status
        when :converted then record_converted(result)
        when :failed then record_failed(result)
        else record_skipped(result)
        end
      end
    end

    def summary
      Summary.new(@options, self).print
    end

    def write_report
      return if @options.report_path.nil?

      ReportWriter.new(@options.report_path, @results).write
      puts @lines.report(@options.report_path)
    end

    def failed?
      @failures.any?
    end

    private

    def print_mode
      @lines.mode(@options).each { |line| puts line }
    end

    def record_converted(result)
      @counts[:converted] += 1
      @source_bytes += result.source_size
      @target_bytes += result.target_size
      [[:stdout, @lines.converted(result, @index, @total)]]
    end

    def record_skipped(result)
      @counts[:skipped] += 1
      return [] unless @options.verbose

      [[:stdout, @lines.skipped_result(result, @index, @total)]]
    end

    def record_failed(result)
      @counts[:failed] += 1
      @failures << result
      [[:stderr, @lines.failed(result, @index, @total)]]
    end

    def record_skip_failure(skip)
      @mutex.synchronize do
        plan = Plan.new(source: skip.source, kind: skip.reason, in_place: false)
        result = Result.new(plan: plan, status: :failed, message: skip.message)
        @results << result
        @failures << result
        @counts[:failed] += 1
        warn @lines.error(skip.source, skip.message)
      end
    end
  end
end
