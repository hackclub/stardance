module WrappedHelper
  def wrapped_num(value) = number_with_delimiter(value)

  def wrapped_hours(value) = number_with_precision(value, precision: 1)

  def wrapped_date(date) = date&.strftime("%b %d, %Y")

  def wrapped_multiplier(value) = value ? "#{wrapped_hours(value)}×" : "—"

  def wrapped_stardust(amount, prefix: nil)
    safe_join([ stardust_icon(extra_class: "wrapped-page__stardust-icon"), prefix, wrapped_num(amount) ])
  end

  def wrapped_link(project, *modifiers)
    link_to project[:title], project_path(project[:id]),
            class: [ "wrapped-page__link", *modifiers.map { |m| "wrapped-page__link--#{m}" } ]
  end

  def wrapped_purchase_image(order)
    attachment = ActiveStorage::Attachment.find_by(id: order[:image_attachment_id])
    return if attachment.nil?

    image_tag(
      attachment.blob.variable? ? attachment.variant(:carousel_lg) : attachment.blob,
      alt: "", class: "wrapped-page__highlight-image", loading: "lazy", decoding: "async"
    )
  end

  def wrapped_activity_summary(activity)
    "#{pluralize(wrapped_num(activity[:active_days]), 'active day')} · #{distance_of_time_in_words(activity[:total_seconds])} coded"
  end

  def wrapped_activity_days(days, detailed: false)
    safe_join(days.map do |day|
      classes = class_names(
        "wrapped-page__activity-day",
        "wrapped-page__activity-day--level-#{day[:level]}",
        "wrapped-page__activity-day--sticky" => day[:sticky]
      )
      title = if detailed
        "#{wrapped_date(day[:date])} · #{distance_of_time_in_words(day[:seconds])}#{' · Sticky Streak window' if day[:sticky]}"
      end
      tag.span(class: classes, title: title, aria: { hidden: true })
    end)
  end

  # Slide wrapper + header in one call. `slug` becomes the "wrapped-<slug>" id.
  # Skips the header when no title is given (the intro slide).
  def wrapped_slide(label, slug, variant: nil, title: nil, intro: nil, action: nil, &block)
    id = "wrapped-#{slug}"
    render(layout: "wrapped/slide", locals: { label: label, id: id, variant: variant }.compact) do
      safe_join([
        if title
          render("wrapped/slide_header", { label: label, id: id, title: title, intro: intro, action: action }.compact)
        end,
        capture(&block)
      ])
    end
  end

  def wrapped_nav_button(name, **options)
    text = name.to_s.capitalize
    tag.div(class: class_names("wrapped-page__nav-button", "wrapped-page__nav-button--next" => name == :next)) do
      render ActionButtonComponent.new(
        text: text, size: :small, surface: :dark, type: :button,
        class: "wrapped-page__nav-action",
        data: { wrapped_slides_target: name, action: "click->wrapped-slides##{name}" },
        aria: { label: "#{text} slide" },
        **options
      )
    end
  end
end
