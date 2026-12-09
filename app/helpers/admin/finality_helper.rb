module Admin::FinalityHelper
  def winner_status_badge(selection, counts)
    status = Finality::RaffleDraw.winner_status(counts, banned: selection.user.banned?)
    label = { valid: "Valid winner", invalid: "Invalid winner", pending: "Not reviewed yet" }.fetch(status)

    tag.span(label, class: "finality-draw__winner-status finality-draw__winner-status--#{status}")
  end

  def entry_review_label(counts)
    return "No recorded entries" if counts.blank?

    if counts.one?
      status, total = counts.first
      "#{pluralize(total, "entry")} #{status.humanize.downcase}"
    else
      counts.sort.map { |status, total| "#{total} #{status.humanize.downcase}" }.join(" · ")
    end
  end
end
