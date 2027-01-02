# frozen_string_literal: true

module MediaCompressor
  # Command line entry point.
  class CLI
    def initialize(argv, stdin: $stdin)
      @argv = argv
      @stdin = stdin
      @verbose = false
    end

    def run
      SignalHandlers.with_handlers do
        options = Args.parse(@argv, stdin: @stdin)
        @tracker = ProcessTracker.new
        @verbose = options.verbose
        $stdout.sync = true if $stdout.tty?
        @style = Style.new(color_enabled?)
        reporter = Reporter.new(options, 0, style: @style)
        reporter.header
        build_reporter(options, reporter)

        options.apply ? apply(options, reporter) : dry_run(reporter)
      end
    rescue ArgumentError => e
      warn "Error! #{TerminalText.sanitize(e.message)}"
      warn ''
      warn Args.usage
      1
    rescue MissingToolError => e
      warn "Error! #{TerminalText.sanitize(e.message)}"
      1
    rescue Interrupt
      @tracker&.cancel
      warn 'Interrupted. Some files may already have been converted.'
      SignalHandlers.exit_code
    rescue StandardError => e
      warn "Error! #{TerminalText.sanitize(e.message)}"
      e.backtrace.each { |line| warn TerminalText.sanitize(line) } if @verbose
      1
    end

    private

    def build_reporter(options, reporter)
      preparation = InputPreparation.new(options, stdin: @stdin, io: $stdout, style: @style)
      paths, discovered, metadata = preparation.inputs
      probe = prepare_probe(options)
      ProbeWarmer.new(options, probe, paths, io: $stdout, style: @style).run if probe
      all_plans, skips = preparation.plan(paths, discovered, metadata, probe)
      @report_guard = ReportPathGuard.new(options, paths, all_plans, discovered: discovered)
      @report_guard.validate!
      plans = options.limit ? all_plans.first(options.limit) : all_plans
      reporter.total = plans.length
      @plans = plans
      @probe = probe
      skips.each { |skip| reporter.skip(skip) }
      report_limit(plans, all_plans)
    end

    def prepare_probe(options)
      return nil unless options.apply || options.probe

      Tools.require!(*probe_tools(options))
      Probe.new(Tools.find('ffprobe'), Tools.find('sips'), tracker: @tracker)
    end

    def probe_tools(options)
      return Tools.required_for(options) if options.apply

      tools = []
      tools << 'ffprobe' if options.only.include?(:video) || options.only.include?(:audio)
      tools
    end

    def report_limit(plans, all_plans)
      return if plans.length == all_plans.length

      puts "Limit: processing #{plans.length} of #{all_plans.length} planned conversions."
      puts
    end

    def dry_run(reporter)
      @plans.each { |plan| reporter.plan(plan) }
      reporter.summary
      reporter.failed? ? 1 : 0
    end

    def color_enabled?
      $stdout.tty? && ENV['NO_COLOR'].nil? && ENV['TERM'] != 'dumb'
    end

    def apply(options, reporter)
      Preflight.new(options, @plans).run
      limits = JobLimits.new(options.jobs, @plans)
      progress = ProgressDisplay.new(io: $stdout, slots: limits.slots, style: @style)
      begin
        log = lambda do |line|
          width = TerminalText.tty_width($stdout)
          text = width ? TerminalText.truncate(line, width) : TerminalText.sanitize(line)
          progress.log(@style.dim(text))
        end
        paths = { ffmpeg: Tools.find('ffmpeg'), sips: Tools.find('sips'), exiftool: Tools.find('exiftool') }
        converter = Converter.new(options, @probe, paths, log: log, tracker: @tracker)
        JobRunner.new(limits, converter, progress, reporter).run
      ensure
        progress.close
      end
      reporter.summary
      @report_guard&.validate!
      reporter.write_report
      reporter.failed? ? 1 : 0
    end
  end
end
