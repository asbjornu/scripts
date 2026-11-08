# frozen_string_literal: true

module MediaCompressor
  # Video pixel format knowledge for Apple-compatible conversion and alpha checks.
  module VideoPixelFormats
    NAMED_DEPTHS = {
      'nv12' => 8, 'nv21' => 8, 'nv16' => 8, 'nv61' => 8, 'nv20' => 10,
      'p010' => 10, 'p012' => 12, 'p016' => 16,
      'p210' => 10, 'p212' => 12, 'p216' => 16,
      'p410' => 10, 'p412' => 12, 'p416' => 16,
      'rgb48' => 16, 'bgr48' => 16, 'rgba64' => 16, 'bgra64' => 16,
      'argb64' => 16, 'abgr64' => 16,
      'xv30' => 10, 'xv36' => 12, 'xv48' => 16
    }.freeze

    module_function

    def hevc_pix_fmt(pix_fmts)
      depth = Array(pix_fmts).map { |fmt| depth(fmt) }.max.to_i
      depth = 8 if depth.zero?
      return nil if depth > 10

      depth > 8 ? 'yuv420p10le' : 'yuv420p'
    end

    def depth(pix_fmt)
      name = pix_fmt.to_s.downcase.sub(/(?:le|be)\z/, '')
      return NAMED_DEPTHS[name] if NAMED_DEPTHS.key?(name)

      match = name.match(/\A(?:gbrpf|grayf|rgbf|rgbaf|bgraf|argbf|abgrf)(\d+)\z/)
      return match[1].to_i if match
      return 10 if name.match?(/(?:y210|y410)\z/)
      return 12 if name.match?(/(?:y212|y412)\z/)
      return 16 if name.match?(/(?:y216|y416)\z/)

      match = name.match(/(?:^|[^0-9])(9|10|12|14|16)\z/)
      match ? match[1].to_i : 8
    end

    def deeper_than_eight_bit?(pix_fmts)
      Array(pix_fmts).any? { |format| depth(format) > 8 }
    end

    def transparent_pix_fmt?(pix_fmt)
      pix_fmt.to_s.downcase.match?(/\A(?:yuva|ya\d|rgba|bgra|argb|abgr|gbrap|ayuv|vuya|pal8)/)
    end
  end
end
