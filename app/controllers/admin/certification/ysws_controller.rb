class Admin::Certification::YswsController < Admin::Certification::ApplicationController
  FILTER_SESSION_KEY = :admin_ysws_review_filters
  MAX_FLOW_SKIP_IDS = 100
  FLOW_STEP_LIMIT = 100

  helper_method :ysws_review_flow_enabled?, :flow_mode?, :flow_params, :flow_step, :flow_step_limit

  def index
    authorize ::Certification::Ysws
    if params[:reset_filters].present?
      session.delete(FILTER_SESSION_KEY)
      redirect_to admin_certification_ysws_reviews_path
      return
    end

    filters = ysws_review_filter_params? ? {} : ysws_review_filters
    if params.key?(:project_type)
      if params[:project_type].present?
        filters["project_type"] = params[:project_type]
      else
        filters.delete("project_type")
      end
    end
    if params.key?(:sort)
      sort = params[:sort].presence_in(%w[length todo age ai])
      if sort
        filters["sort"] = sort
        filters["dir"] = params[:dir] == "asc" ? "asc" : "desc"
      else
        filters.delete("sort")
        filters.delete("dir")
      end
    end
    session[FILTER_SESSION_KEY] = filters

    @project_type   = filters["project_type"].presence
    @sort           = filters["sort"].presence_in(%w[length todo age ai])
    @dir            = filters["dir"] == "asc" ? "asc" : "desc"

    @search = params[:search].to_s.strip

    # Every pending review, whatever its integrity state: the GOI goes first, and
    # integrity waits on it (Certification::Integrity.past_goi).
    queue = ::Certification::Ysws.software_only.reviewable.pending.unclaimed_or_claimed_by(current_user)

    @type_counts = queue.group("projects.project_type").count

    scope =
      if @search.present?
        ::Certification::Ysws.search(@search)
      else
        @project_type ? queue.by_project_type(@project_type) : queue
      end

    scope = scope.with_todo_devlog_count.includes(:project, :user, :integrity_check, :claimed_by, :mac_analysis)

    default_dir = @search.present? ? :desc : :asc

    scope =
      case @sort
      when "length" then scope.order(Arel.sql("certification_ysws_reviews.original_minutes #{@dir}"))
      when "todo"   then scope.order(Arel.sql("todo_devlog_count #{@dir}"))
      when "age"    then scope.order(Arel.sql("certification_ysws_reviews.created_at #{@dir}"))
      else               scope.order(created_at: default_dir)
      end

    @reviews = scope.to_a

    if @sort == "ai"
      @reviews.sort_by! { |review| Float(review.mac_analysis&.core_signals&.dig("ai_coding_pct"), exception: false) || -1 }
      @reviews.reverse! if @dir == "desc"
    end
  end

  def show
    @review = ::Certification::Ysws
      .includes(:project, :user, :reviewer, :ship_cert, :mac_analysis, :devlog_reviews)
      .find(params[:id])
    authorize @review

    if @review.project.nil?
      redirect_to admin_certification_ysws_reviews_path, alert: "Review ##{@review.id} has no associated project."
      return
    end
    @flow_mode = flow_mode?

    # Claim this review for the current admin so it drops off everyone else's
    # queue. Already-decided reviews (reached via "prior reviews" history
    # links) are read-only and aren't claimed.
    @ship_cert = @review.effective_ship_cert
    @ship_cert_from_earlier_ship = @review.ship_cert_from_earlier_ship?

    if @review.pending?
      claimed = ::Certification::Ysws.atomic_claim!(@review.id, current_user)
      if claimed.nil?
        redirect_to admin_certification_ysws_reviews_path, alert: "This review is currently claimed by another admin."
        return
      end
      @review.claimed_by_id = claimed.claimed_by_id
      @review.claimed_at = claimed.claimed_at
    end

    # Check if review is already in unified DB
    @review.check_and_update_unified_db_status!

    # Earlier reviews of the same project. Their devlogs are shown frozen
    # (read-only) for context, oldest first, with only the current review's
    # devlogs editable.
    @prior_reviews = ::Certification::Ysws
      .where(project_id: @review.project_id)
      .where("id < ?", @review.id)
      .includes(:devlog_reviews)
      .order(:id)

    # Prior (frozen) + current devlogs, in display order, counted together in
    # the header, time stats, and chart.
    @all_devlog_reviews = @prior_reviews.flat_map(&:devlog_reviews) + @review.devlog_reviews.to_a

    devlog_minutes = @all_devlog_reviews.map(&:original_minutes).compact

    deducted_minutes = @all_devlog_reviews.sum(&:deducted_minutes)

    @stats = {
      total_minutes: devlog_minutes.sum,
      avg_minutes: devlog_minutes.any? ? (devlog_minutes.sum.to_f / devlog_minutes.count) : 0,
      max_minutes: devlog_minutes.max || 0,
      deducted_minutes: deducted_minutes,
      # Prior reviews render read-only and can't change on this page, so the
      # live recompute treats their share as a constant and only re-sums the
      # editable cards.
      frozen_deducted_minutes: deducted_minutes - @review.devlog_reviews.sum(&:deducted_minutes)
    }

    @repo_info = helpers.parse_repo_info(@review.project.repo_url)
    if @repo_info
      platform = @repo_info[:platform]
      username = @repo_info[:username]
      @contribution_data = ::Certification::YswsService.fetch_contributions(platform, username)
    end

    @mac_analysis = @review.mac_analysis

    # Flag-gated keyboard-shortcut layer for the review GUI (j/k nav, verdict
    # keys, lapse lightbox). Off by default; attaches its Stimulus controller
    # only when enabled for this reviewer.
    @ysws_review_shortcuts = Flipper.enabled?(:ysws_review_shortcuts, current_user)

    # Recordings, commits and the devlog cards themselves are not built here: a
    # big project has too many to fit in one request. Each devlog loads in its
    # own request (Ysws::DevlogsController) and the recordings gallery loads on
    # demand (Ysws::RecordingsController).
  end

  def next
    authorize ::Certification::Ysws, :update?

    unless ysws_review_flow_enabled?
      redirect_to admin_certification_ysws_reviews_path,
                  alert: "The faster review flow isn't enabled for your account."
      return
    end

    redirect_to_next_flow_review(empty_notice: "Nothing in the queue to review right now.", step: flow_step)
  end

  # Whether this repo is already in the unified DB under another YSWS program.
  # Fetched from the sidebar after page load rather than during #show — the
  # Airtable round trip is far too slow to hold the review page on.
  def double_dip
    @review = ::Certification::Ysws.includes(:project).find(params[:id])
    authorize @review, :show?

    submissions = ::Certification::UnifiedYswsService.double_dip_submissions(@review.project&.repo_url)
    programs = submissions.filter_map(&:program_name).uniq

    render json: {
      double_dipped: submissions.any?,
      programs_label: programs.any? ? programs.to_sentence : "another YSWS"
    }
  end

  def commits
    @review = ::Certification::Ysws.includes(:project).find(params[:id])
    authorize @review, :show?

    return render json: { by_devlog: {}, repo_url: nil } if @review.project.nil?

    commits_by_devlog = ::Certification::CommitLoader.call(windows: @review.devlog_windows, project: @review.project)

    by_devlog = commits_by_devlog.transform_keys(&:to_s).transform_values do |commits|
      commits.map { |c|
        {
          sha:         c[:sha],
          short_sha:   c[:sha]&.first(7),
          message:     c[:message]&.lines&.first&.strip,
          author_name: c[:author_name],
          authored_at: c[:authored_at],
          additions:   c[:additions] || 0,
          deletions:   c[:deletions] || 0,
          url:         c[:url]
        }
      }
    end

    render json: { by_devlog: by_devlog, repo_url: @review.project.repo_url }
  end

  private

  def ysws_review_filters
    session[FILTER_SESSION_KEY].to_h.slice("project_type", "sort", "dir")
  end

  def ysws_review_filter_params?
    params.key?(:project_type) || params.key?(:sort) || params.key?(:dir)
  end

  def ysws_review_flow_enabled?
    Flipper.enabled?(:ysws_review_flow, current_user)
  end

  def flow_mode?
    ActiveModel::Type::Boolean.new.cast(params[:flow]) && ysws_review_flow_enabled?
  end

  def skipped_review_ids
    params[:skip].to_s.split(",")
      .filter_map { |id| Integer(id, exception: false) }
      .select(&:positive?)
      .uniq
      .first(MAX_FLOW_SKIP_IDS)
  end

  def flow_step
    requested = Integer(params[:step], exception: false)
    return 1 unless requested

    requested.clamp(1, flow_step_limit)
  end

  def flow_step_limit
    FLOW_STEP_LIMIT
  end

  def next_flow_step
    flow_step + 1
  end

  def flow_params(skip_ids = skipped_review_ids, step: flow_step)
    { flow: 1, step: step, skip: skip_ids.join(",").presence }.compact
  end

  def current_review_params
    flow_mode? ? flow_params : {}
  end

  def complete_blocked(message, status: :unprocessable_entity)
    respond_to do |format|
      format.html do
        redirect_to admin_certification_ysws_review_path(@review || params[:id], current_review_params),
                    alert: message
      end
      format.json do
        render json: { success: false, error: message }, status: status
      end
    end
  end

  def claimed_for_completion?
    return true if @review.claimed_by?(current_user)

    claimed = ::Certification::Ysws.atomic_claim!(@review.id, current_user)
    if claimed
      @review.claimed_by_id = claimed.claimed_by_id
      @review.claimed_at = claimed.claimed_at
    end
    claimed.present?
  end

  def redirect_to_next_flow_review(skipped_ids: skipped_review_ids, step: flow_step, empty_notice:)
    if step > flow_step_limit
      redirect_to admin_certification_ysws_reviews_path,
                  notice: "Review flow finished. You reached the #{flow_step_limit}-project limit."
      return
    end

    if (review = next_flow_review(skipped_ids))
      redirect_to admin_certification_ysws_review_path(review, flow_params(skipped_ids, step: step))
    else
      redirect_to admin_certification_ysws_reviews_path, notice: empty_notice
    end
  end

  def next_flow_review(skipped_ids)
    candidates = flow_candidate_scope(skipped_ids)
    candidates = candidates.is_a?(Array) ? candidates.first(MAX_FLOW_SKIP_IDS) : candidates.limit(MAX_FLOW_SKIP_IDS)
    candidates.each do |review|
      claimed = ::Certification::Ysws.atomic_claim!(review.id, current_user)
      return claimed if claimed
    end

    nil
  end

  def flow_candidate_scope(skipped_ids)
    filters = ysws_review_filters
    project_type = filters["project_type"].presence
    sort = filters["sort"].presence_in(%w[length todo age ai])
    dir = filters["dir"] == "asc" ? "asc" : "desc"

    scope = ::Certification::Ysws.software_only.reviewable.pending.unclaimed_or_claimed_by(current_user)
    scope = scope.by_project_type(project_type) if project_type
    scope = scope.where.not(id: skipped_ids) if skipped_ids.any?
    scope = scope.with_todo_devlog_count
    scope = scope.includes(:mac_analysis) if sort == "ai"

    scope = case sort
    when "length" then scope.order(Arel.sql("certification_ysws_reviews.original_minutes #{dir}"))
    when "todo"   then scope.order(Arel.sql("todo_devlog_count #{dir}"))
    when "age"    then scope.order(Arel.sql("certification_ysws_reviews.created_at #{dir}"))
    else               scope.order(created_at: :asc)
    end

    if sort == "ai"
      reviews = scope.to_a.sort_by { |review| Float(review.mac_analysis&.core_signals&.dig("ai_coding_pct"), exception: false) || -1 }
      dir == "desc" ? reviews.reverse : reviews
    else
      scope
    end
  end

  public

  def report_fraud
    @review = ::Certification::Ysws.find(params[:id])
    authorize @review, :report_fraud?

    report = ::Project::Report.new(
      project_id: @review.project_id,
      reporter_id: current_user.id,
      reason: "YSWS project flag",
      details: params[:details],
      status: :pending
    )

    if report.save
      render json: { success: true, message: "Report submitted successfully" }, status: :created
    else
      render json: { success: false, errors: report.errors.full_messages }, status: :unprocessable_entity
    end
  end

  def unclaim
    @review = ::Certification::Ysws.includes(:project).find(params[:id])
    authorize @review, :unclaim?

    if @review.release_claim!
      Rails.logger.info "[YSWS#unclaim] user=#{current_user.id} review=#{@review.id} Released claim"
      redirect_to admin_certification_ysws_reviews_path,
                  notice: "Unclaimed review for “#{@review.project&.title || "Review ##{@review.id}"}.”"
    else
      redirect_to admin_certification_ysws_reviews_path,
                  alert: "That review can no longer be unclaimed."
    end
  end

  def complete
    Rails.logger.info "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} Starting complete action"

    @review = ::Certification::Ysws.includes(:devlog_reviews).find(params[:id])
    authorize @review, :update?

    if (blocker = @review.completion_blocker)
      Rails.logger.warn "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} Blocked: #{blocker}"
      return complete_blocked(blocker)
    end

    unless claimed_for_completion?
      Rails.logger.warn "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} Blocked: claim lost"
      return complete_blocked("This review is no longer claimed by you.", status: :conflict)
    end

    @review.complete_by!(current_user)
    Rails.logger.info "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} Marked reviewed_at=#{@review.reviewed_at}; enqueuing AirtableSyncJob"

    ::Certification::YswsAirtableSyncJob.perform_later(@review.id)
    Rails.logger.info "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} AirtableSyncJob enqueued successfully"

    if flow_mode?
      redirect_to_next_flow_review(step: next_flow_step, empty_notice: "Review completed. No more reviews in this flow.")
    else
      redirect_to admin_certification_ysws_reviews_path,
                  notice: "Review completed! It syncs to Airtable once integrity has signed off."
    end
  rescue Pundit::NotAuthorizedError
    raise
  rescue StandardError => e
    skip_authorization unless pundit_policy_authorized?
    Rails.logger.error "[YSWS#complete] user=#{current_user&.id} review=#{params[:id]} #{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
    Rails.error.report(e, context: { category: "certification.ysws", ysws_review_id: params[:id], user_id: current_user&.id })
    complete_blocked("Failed to complete review: #{e.message}. Let AVD know!")
  end

  def skip
    @review = ::Certification::Ysws.find(params[:id])
    authorize @review, :update?

    unless ysws_review_flow_enabled?
      redirect_to admin_certification_ysws_reviews_path,
                  alert: "The faster review flow isn't enabled for your account."
      return
    end

    skip_ids = (skipped_review_ids | [ @review.id ]).last(MAX_FLOW_SKIP_IDS)
    released = @review.claimed_by?(current_user) && @review.release_claim!
    Rails.logger.info "[YSWS#skip] user=#{current_user&.id} review=#{@review.id} claim_released=#{!!released}"

    redirect_to_next_flow_review(
      skipped_ids: skip_ids,
      step: next_flow_step,
      empty_notice: "No more reviews in this flow."
    )
  end

  def resync
    @review = ::Certification::Ysws.find(params[:id])
    authorize @review

    unless @review.reviewed_at?
      redirect_to admin_certification_ysws_review_path(@review), alert: "Cannot resync a review that hasn't been completed."
      return
    end

    ::Certification::YswsAirtableSyncJob.perform_later(@review.id)
    redirect_to admin_certification_ysws_review_path(@review), notice: "Airtable resync enqueued for review ##{@review.id}."
  end

  # Reverses a completed review: back to pending, Airtable submission record
  # deleted. Admin-only, and never for returned reviews (see YswsPolicy#undo?).
  # reset_devlogs=1 also takes every devlog verdict back to pending.
  def undo
    @review = ::Certification::Ysws.find(params[:id])
    authorize @review, :undo?

    reset_devlogs = ActiveModel::Type::Boolean.new.cast(params[:reset_devlogs]).present?
    result = ::Certification::YswsReviewUndoer.new(@review, reset_devlogs: reset_devlogs).call
    unless result.undone
      return redirect_to admin_certification_ysws_review_path(@review),
                         alert: "That review can't be undone."
    end

    # PaperTrail carries the field-level diff but no whodunnit, so this line is
    # the record of who reversed what — including the unified record id, which
    # the reversal itself throws away.
    Rails.logger.info "[YSWS#undo] user=#{current_user&.id} review=#{@review.id} " \
                      "Reset to pending; airtable_record_deleted=#{result.airtable_record_deleted} " \
                      "unified_record_id=#{result.unified_record_id} " \
                      "devlog_reviews_reset=#{result.devlog_reviews_reset}"

    # Back to the review itself, not the queue: #show re-claims it for the
    # admin who just undid it, so they can pick the review straight back up.
    notice = "Review ##{@review.id} reset to pending."
    notice += " #{result.devlog_reviews_reset} devlog verdict(s) cleared." if result.devlog_reviews_reset.positive?
    redirect_to admin_certification_ysws_review_path(@review), notice: notice
  rescue Pundit::NotAuthorizedError
    raise
  rescue StandardError => e
    Rails.logger.error "[YSWS#undo] user=#{current_user&.id} review=#{params[:id]} #{e.class}: #{e.message}"
    Rails.error.report(e, context: { category: "certification.ysws", ysws_review_id: params[:id], user_id: current_user&.id })
    redirect_to admin_certification_ysws_review_path(params[:id]),
                alert: "Failed to undo review: #{e.message}"
  end

  def return_to_ship_cert
    @review = ::Certification::Ysws.find(params[:id])
    authorize @review, :update?

    recert_reason = params[:recert_reason].to_s.strip.truncate(::Post::ShipEvent::RETURN_REASON_MAX_LENGTH, omission: "")
    if recert_reason.blank?
      return render json: { success: false, error: "A reason is required." }, status: :unprocessable_entity
    end

    if ::Certification::Ship.pending.exists?(project_id: @review.project_id)
      return render json: { success: false, error: "This project already has a pending ship certification." }, status: :unprocessable_entity
    end

    if @review.project.ships_queued_for_review?
      return render json: { success: false, error: "Ships are queued behind this project's returned review. Resolve that review first." }, status: :unprocessable_entity
    end

    ActiveRecord::Base.transaction do
      approved_certs = ::Certification::Ship
        .where(project_id: @review.project_id, status: :approved)
        .lock
      approved_cert = approved_certs.find_by(id: @review.ship_cert_id) ||
                      approved_certs.find_by(post_ship_event_id: @review.post_ship_event_id) ||
                      approved_certs.nearest_before(@review.post_ship_event).first ||
                      approved_certs.order(Arel.sql("decided_at DESC NULLS LAST"), id: :desc).first

      new_cert = ::Certification::Ship.create!(
        project_id: @review.project_id,
        post_ship_event_id: @review.post_ship_event_id,
        recert_reason: recert_reason, # codeql[rb/cleartext-storage-sensitive-data]
        returned_by_id: current_user.id
      )
      @review.update!(returned_at: Time.current)

      if approved_cert&.transfer_external_certification_id_to!(new_cert)
        ::ExternalDashboard::CertReturnJob.perform_later(new_cert.id)
      elsif approved_cert
        # Nothing to hand over yet, so the return can't be sent and used to just vanish.
        # Pushing the approved cert gets a UUID back off the dashboard's duplicate
        # response, and the job chains the return itself once it lands.
        ::ExternalDashboard::ShipWebhookJob.perform_later(approved_cert.id)
      else
        OperationalAlert.report(
          "YSWS return has no approved ship cert to chain from",
          severity: :error,
          context: { category: "certification.ysws", ysws_review_id: @review.id, project_id: @review.project_id, new_cert_id: new_cert.id }
        )
      end
    end

    render json: {
      success: true,
      message: "Project returned to ship certification queue.",
      redirect_url: admin_certification_ysws_reviews_path
    }, status: :ok
  rescue StandardError => e
    Rails.error.report(e, context: { category: "certification.ysws", ysws_review_id: params[:id], user_id: current_user&.id })
    render json: { success: false, error: "Failed to return to ship certs: #{e.message}" }, status: :unprocessable_entity
  end
end
