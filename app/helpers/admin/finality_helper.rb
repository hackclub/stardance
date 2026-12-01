module Admin::FinalityHelper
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
