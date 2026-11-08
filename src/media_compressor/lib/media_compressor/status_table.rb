# frozen_string_literal: true

module MediaCompressor
  # Renders and updates rows in the fixed-column file status table.
  class StatusTable
    SPINNER = ['|', '/', '-', '\\'].freeze

    def initialize(style)
      @renderer = StatusRowRenderer.new(style)
    end

    def active(job, width, now = Time.now)
      @renderer.render(job[:plan], job[:index], job[:total], width, {
                         state: (job[:detail] || job[:phase]).to_s,
                         state_color: stage_color(job),
                         spinner: spinner(now),
                         fraction: job[:fraction],
                         detail: ''
                       })
    end

    def converted(result, index, total, width)
      saved = Formats.savings_percent(result.source_size, result.target_size) / 100.0
      @renderer.render(result.plan, index, total, width, {
                         state: 'converted',
                         state_color: :green,
                         spinner: '  ',
                         fraction: saved,
                         target: result.plan.in_place ? nil : File.basename(result.plan.target.to_s),
                         detail: "#{compact_size(result.source_size)}→#{compact_size(result.target_size)}"
                       })
    end

    def skipped(result, index, total, width)
      @renderer.render(result.plan, index, total, width, {
                         state: 'skipped',
                         state_color: :yellow,
                         spinner: '  ',
                         fraction: nil,
                         detail: result.message
                       })
    end

    def failed(result, index, total, width)
      @renderer.render(result.plan, index, total, width, {
                         state: 'failed',
                         state_color: :red,
                         spinner: '  ',
                         fraction: nil,
                         detail: result.message
                       })
    end

    private

    def spinner(now)
      "#{SPINNER[(now.to_f * 4).to_i % SPINNER.length]} "
    end

    def stage_color(job)
      %i[fingerprinting metadata verifying finalizing].include?(job[:phase]) ? :yellow : :cyan
    end

    def compact_size(bytes)
      Formats.human_size(bytes).delete(' ')
    end
  end
end
