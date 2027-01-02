# frozen_string_literal: true

module MediaCompressor
  # Routes termination signals through interrupt-based cancellation cleanup.
  module SignalHandlers
    SIGNALS = %w[TERM HUP].freeze

    module_function

    def with_handlers
      return yield unless Thread.current == Thread.main

      previous = {}
      @signal_name = nil
      SIGNALS.each do |name|
        previous[name] = Signal.trap(name, 'IGNORE')
        Signal.trap(name) { handle(name) } unless previous[name] == 'IGNORE'
      end
      yield
    ensure
      previous&.each { |name, handler| Signal.trap(name, handler) }
    end

    def handle(name)
      return if @signal_name

      @signal_name = name
      Thread.main.raise(Interrupt)
    end

    def exit_code
      return 130 unless @signal_name

      128 + Signal.list.fetch(@signal_name)
    end
  end
end
