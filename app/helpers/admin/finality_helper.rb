module Admin::FinalityHelper
  def winner_status_badge(selection, counts)
    status, label = if selection.user.banned? || counts.blank? || counts.keys.intersect?(Finality::INELIGIBLE_STATUSES + [ "removed" ])
      [ "invalid", "Invalid winner" ]
    elsif counts.keys == [ "approved" ]
      [ "valid", "Valid winner" ]
    else
      [ "pending", "Not reviewed yet" ]
    end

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
