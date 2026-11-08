# frozen_string_literal: true

module MediaCompressor
  # Checks encoded video output uses the expected Apple-compatible pixel format.
  class VideoOutputCheck
    def initialize(video_codec)
      @video_codec = video_codec
    end

    def verify(plan, source, output)
      return if plan.kind == :video_remux

      raise VerificationError, 'H.264 output cannot preserve source bit depth' if
        @video_codec == 'h264' && VideoPixelFormats.deeper_than_eight_bit?(source[:video_pix_fmts])

      actual = Array(output[:video_pix_fmts]).first
      expected = expected_format(source)
      return if same_format?(actual, expected)

      raise VerificationError, "expected video pixel format #{expected}, got #{actual.inspect}"
    end

    private

    def expected_format(source)
      return VideoPixelFormats.hevc_pix_fmt(source[:video_pix_fmts]) if @video_codec == 'hevc'

      'yuv420p'
    end

    def same_format?(actual, expected)
      actual && expected && normalize(actual) == normalize(expected)
    end

    def normalize(format)
      format.to_s.downcase.sub(/\Ayuvj(?=\d)/, 'yuv')
    end
  end
end
