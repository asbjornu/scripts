# frozen_string_literal: true

module MediaCompressor
  # Verifies converted image dimensions and transparency.
  class ImageVerifier
    def initialize(probe)
      @probe = probe
    end

    def verify(plan, temp)
      source = @probe.image(plan.source)
      output = @probe.image(temp)
      raise VerificationError, "expected HEIC, got #{output[:format].inspect}" unless output[:format].to_s.casecmp('heic').zero?

      verify_dimensions(source, output)
      verify_alpha(plan, source, output)
    end

    private

    def verify_dimensions(source, output)
      return if output[:width] == source[:width] && output[:height] == source[:height]

      raise VerificationError,
            "image dimensions changed from #{source[:width]}x#{source[:height]} to #{output[:width]}x#{output[:height]}"
    end

    def verify_alpha(plan, source, output)
      return unless alpha_present?(source[:alpha])
      return if alpha_present?(output[:alpha])
      return if ImageTransparency.unused_alpha?(plan.source, source[:format])

      raise VerificationError, 'image transparency was lost'
    end

    def alpha_present?(value)
      %w[yes true 1].include?(value.to_s.downcase)
    end
  end
end
