# frozen_string_literal: true

require_relative 'unicode_width_data'

module MediaCompressor
  # Measures terminal cell widths, including emoji-presentation sequences.
  module UnicodeWidth
    ZERO_WIDTH_RANGES = UnicodeWidthData::ZERO_WIDTH_RANGES
    WIDE_RANGES = UnicodeWidthData::WIDE_RANGES
    VS16 = "\uFE0F"
    ZWJ = "\u200D"
    EMOJI_MODIFIERS = (0x1f3fb..0x1f3ff).freeze
    REGIONAL_INDICATORS = (0x1f1e6..0x1f1ff).freeze

    module_function

    def width(text)
      clusters(text).sum { |cluster| cluster_width(cluster) }
    end

    def char_width(char)
      codepoint = char.ord
      return 0 if control?(codepoint)
      return 1 if codepoint < 0x7f
      return 0 if zero_width?(codepoint)
      return 2 if wide?(codepoint)

      1
    end

    def clusters(text)
      text.to_s.grapheme_clusters
    end

    def cluster_width(cluster)
      first = cluster[0]
      return 0 if first.nil? || control?(first.ord)
      return 2 if emoji_cluster?(cluster)

      cluster.each_char.sum { |char| char_width(char) }
    end

    def emoji_cluster?(cluster)
      return true if cluster.include?(VS16)

      chars = cluster.each_char.to_a
      emoji_modifier?(chars) || regional_indicator_pair?(chars) || joined_emoji?(chars)
    end

    def emoji_modifier?(chars)
      chars.any? { |char| EMOJI_MODIFIERS.cover?(char.ord) }
    end

    def regional_indicator_pair?(chars)
      chars.count { |char| REGIONAL_INDICATORS.cover?(char.ord) } >= 2
    end

    def joined_emoji?(chars)
      chars.include?(ZWJ) && chars.any? { |char| char_width(char) >= 2 }
    end

    def control?(codepoint)
      codepoint < 0x20 || (0x7f..0x9f).cover?(codepoint)
    end

    def zero_width?(codepoint)
      in_ranges?(ZERO_WIDTH_RANGES, codepoint)
    end

    def wide?(codepoint)
      in_ranges?(WIDE_RANGES, codepoint)
    end

    def in_ranges?(ranges, codepoint)
      range = ranges.bsearch { |candidate| candidate[1] >= codepoint }
      !range.nil? && range[0] <= codepoint
    end
  end
end
