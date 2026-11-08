# frozen_string_literal: true

module MediaCompressor
  # Formats single-line status output to fit the terminal width.
  class StatusLines
    def initialize(style)
      @style = style
      @table = StatusTable.new(style)
    end

    def input(path)
      return @style.dim('Input: standard input') if path.nil?

      prefix = 'Directory: '
      line = TerminalText.fit_with_path(prefix, prefix, Paths.display_path(path), '', width)
      @style.dim(line)
    end

    def mode(options)
      lines = if options.apply
                ['Mode: apply (originals are moved to the Trash after a verified, smaller conversion)']
              else
                ['Mode: dry run (no files will be modified; pass --apply to convert and delete originals)',
                 codec_message(options)]
              end
      lines << 'Originals are kept because --keep-originals was given.' if options.apply && options.keep_originals
      lines << 'Re-encode mode enabled (--reencode).' if options.reencode
      lines
    end

    def plan(plan, include_reason: false)
      category = plan.category.to_s.ljust(6)
      size = Formats.human_size(plan.source_size).rjust(9)
      prefix = "  #{category} #{size}  "
      colored = "  #{@style.cyan(category)} #{size}  "
      line_width = width
      note = target_note(plan, line_width)
      reason = plan.conversion_reason if include_reason
      note = "#{note} [#{reason}]" if reason
      TerminalText.fit_with_path(prefix, colored, Paths.display_path(plan.source), note, line_width)
    end

    def skipped(path, message)
      line = TerminalText.fit_path_message('SKIP    ', Paths.display_path(path), ' (', "#{message})", width)
      @style.yellow(line)
    end

    def error(path, message)
      line = TerminalText.fit_path_message('FAILED  ', Paths.display_path(path), ': ', message.to_s, width)
      @style.red(line)
    end

    def failed(result, index, total)
      @table.failed(result, index, total, width)
    end

    def converted(result, index, total)
      @table.converted(result, index, total, width)
    end

    def skipped_result(result, index, total)
      @table.skipped(result, index, total, width)
    end

    def report(path)
      prefix = 'Report written to '
      line = TerminalText.fit_with_path(prefix, prefix, Paths.display_path(path), '', width)
      @style.green(line)
    end

    private

    def codec_message(options)
      if options.probe
        'Codec and stream checks are enabled (--probe).'
      else
        'Codec and stream checks are performed when --apply runs.'
      end
    end

    def width
      TerminalText.tty_width($stdout)
    end

    def target_note(plan, abbreviate)
      return ' (in place)' if plan.in_place

      name = abbreviate ? TerminalText.abbreviate_path(File.basename(plan.target), 12) : File.basename(plan.target)
      " -> #{name}"
    end
  end
end
