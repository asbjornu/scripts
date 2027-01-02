# frozen_string_literal: true

module MediaCompressor
  # Prints the totals after all files have been processed.
  class Summary
    def initialize(options, report)
      @options = options
      @report = report
      @style = report.style
    end

    def print
      puts
      puts @style.bold('Summary:')
      @options.apply ? print_applied : print_planned
      print_skips
      print_failures
    end

    private

    def print_applied
      saved = @report.source_bytes - @report.target_bytes
      percent = Formats.savings_percent(@report.source_bytes, @report.target_bytes)
      puts "  Converted: #{@report.counts[:converted]} files"
      puts "  Source:    #{Formats.human_size(@report.source_bytes)}"
      puts "  Result:    #{Formats.human_size(@report.target_bytes)}"
      puts "  #{@style.green('Saved:')}     #{Formats.human_size(saved)} (#{percent.round(1)}%)"
      puts "  Skipped:   #{@report.counts[:skipped]} files"
      puts "  #{@style.red('Failed:')}    #{@report.counts[:failed]} files"
    end

    def print_planned
      total = @report.planned_counts.values.sum
      bytes = @report.planned_bytes.values.sum
      puts "  Planned conversions: #{total} files (#{Formats.human_size(bytes)})"
      @report.planned_counts.sort_by { |category, count| [-count, category.to_s] }.each do |category, count|
        print_planned_category(category, count)
      end
    end

    def print_planned_category(category, count)
      bytes = @report.planned_bytes[category]
      puts "    #{category}: #{count} files (#{Formats.human_size(bytes)})"
    end

    def print_skips
      return if @report.skip_counts.empty?

      puts '  Skipped before conversion:'
      @report.skip_counts.sort_by { |reason, count| [-count, reason.to_s] }.each do |reason, count|
        puts "    #{reason.to_s.tr('_', ' ')}: #{count}"
      end
    end

    def print_failures
      return if @report.failures.empty?

      puts '  Failures:'
      @report.failures.each do |result|
        line = TerminalText.fit_path_message(
          '    ', Paths.display_path(result.plan.source), ': ', result.message, TerminalText.tty_width
        )
        puts @style.red(line)
      end
    end
  end
end
