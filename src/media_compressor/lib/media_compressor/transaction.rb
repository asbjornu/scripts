# frozen_string_literal: true

module MediaCompressor
  # Coordinates commit, cleanup, and rollback callbacks for a conversion.
  class Transaction
    def initialize(commit:, cleanup:, rollback:, verify: -> {})
      @commit = commit
      @cleanup = cleanup
      @rollback = rollback
      @verify = verify
      @state = :prepared
    end

    def commit
      return unless @state == :prepared

      begin
        @commit.call
      rescue Interrupt, StandardError
        Thread.handle_interrupt(Object => :never) { @state = :done if @rollback.call }
        raise
      end
      @state = :committed
    end

    def verify
      @verify.call
    end

    def cleanup
      return unless @state == :committed

      @state = :done
      @cleanup.call
    rescue SystemCallError => e
      warn TerminalText.sanitize("Could not clean up recovery file: #{e.message}")
    end

    def rollback
      return if @state == :done

      @state = :done if @rollback.call
    end
  end
end
