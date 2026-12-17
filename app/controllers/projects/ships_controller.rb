class Projects::ShipsController < ApplicationController
  before_action :set_project
  before_action :require_shippable, only: [ :create ]

  def create
    authorize @project, :ship?

    queue_head = @project.ship_queue_head
    latest_review = @project.latest_ship_review
    if queue_head.nil? && latest_review&.pending?
      redirect_to project_path(@project),
                  alert: "Your project is being reviewed. You can ship again once it's approved." and return
    elsif queue_head.nil? && latest_review&.returned? && @project.needs_changes?
      redirect_to project_path(@project),
                  alert: "Your last review wasn't approved — address the feedback and request re-certification instead." and return
    end

    # Everything posts from the modal on the project show page.
    submission_guide_ack = params[:mission_submission_guide_acknowledged].to_s == "1"

    if mission_submission_guide_ack_required? && !submission_guide_ack
      redirect_to project_path(@project),
                  alert: "Read and acknowledge the mission submission guide before shipping." and return
    end

    unless @project.readme_is_raw_github_url?
      flash.now[:warning] = "Your README link doesn't appear to be a raw GitHub URL. Are you sure you're using another Git Hosting provider?"
    end

    reship = has_previous_approved_ships?
    probe_result = reship && !queue_head ? ProjectUrlProbeService.new(@project).call : nil

    @project.with_lock do
      if @project.ship_queue_head != queue_head
        redirect_to project_path(@project), alert: "Your review just changed. Try shipping again." and return
      end
      queue_head = @project.ship_queue_head

      @project.submit_for_review! unless queue_head
      ship_event = Post::ShipEvent.new(body: params[:ship_update].to_s.strip)
      ship_event.uploading_attachments = params.dig(:ship_event, :attachments).present?
      ship_event.save!
      if ship_event.uploading_attachments
        ship_event.attachments.attach(params[:ship_event][:attachments])
        raise ActiveRecord::RecordInvalid, ship_event unless ship_event.valid?
      end
      @post = @project.posts.create!(user: current_user, postable: ship_event)
      maybe_create_mission_submission(ship_event, submission_guide_ack)

      # First Ship: Always create ship certification for manual review    ----------- Ask @AVD if you want to change this! - May need to notify teams of any changes!
      # Reships: If links alive - approves project, create a 'reship' YSWS review, if links dead - Creates ship cert for manual review
      unless queue_head
        if !reship
          cert = @project.ship_reviews.create!(status: :pending, post_ship_event_id: ship_event.id)
          ExternalDashboard::ShipWebhookJob.perform_later(cert.id)
        elsif probe_result.ok?
          @project.start_review! if @project.may_start_review?
          @project.approve! if @project.may_approve?
          @post.postable.update!(certification_status: "approved")
          create_ysws_review(ship_event)
        else
          @project.ship_reviews.create!(
            status: :returned,
            post_ship_event_id: ship_event.id,
            feedback: "Automated URL check failed: #{probe_result.failures.join('; ')}. Please make sure your links are online and public, then re-ship!"
          )
        end
      end
    end

    track_event "project_shipped", { project_id: @project.id, reship: reship, queued: queue_head.present? }

    if queue_head&.certification_status == "returned"
      redirect_to project_path(@project, just_shipped: 1), notice: "Ship added! It'll be reviewed together with your returned ship once you request re-certification."
    elsif queue_head
      redirect_to project_path(@project, just_shipped: 1), notice: "Ship added! It'll be approved together with the review that's already in progress."
    elsif !reship
      redirect_to project_path(@project, just_shipped: 1), notice: "Congratulations! Your project has been submitted for review! While you wait, rate other projects at the voting booth."
    elsif probe_result.ok?
      redirect_to project_path(@project, just_shipped: 1), notice: "Ship submitted! Your project is now out for voting. Rate other projects to help yours get noticed too."
    else
      redirect_to project_path(@project), notice: "We couldn't reach your links. Make sure they're online and public, then submit again!"
    end
  rescue ActiveRecord::RecordInvalid => e
    redirect_back fallback_location: project_path(@project), alert: e.record.errors.full_messages.to_sentence
  rescue ActiveRecord::RecordNotUnique
    redirect_to project_path(@project), alert: "A review is already pending for this project."
  rescue AASM::InvalidTransition
    redirect_to project_path(@project),
                alert: @project.ship_blocked? ? Project::ShipBlock::BLOCKED_MESSAGE : "Your project can't be shipped right now."
  end

  private
    def set_project
      @project = Project.find(params[:project_id])
    end

    def require_shippable
      if @project.shipping_closed?
        redirect_to project_path(@project), alert: Project::SHIPPING_CLOSED_MESSAGE and return
      end
      if @project.ship_blocked? && policy(@project).ship?
        redirect_to project_path(@project), alert: Project::ShipBlock::BLOCKED_MESSAGE and return
      end
      return if @project.shippable?
      redirect_to project_path(@project),
                  alert: @project.mission_review_blocker_message || "Finish the remaining requirements before shipping."
    end

    def mission_submission_guide_ack_required?
      mission = @project.current_mission
      return false if mission.nil? || @project.shipped_to_mission?(mission)
      mission.submission_guide.present?
    end

    def maybe_create_mission_submission(ship_event, submission_guide_acknowledged = false)
      attachment = @project.current_mission_attachment
      return unless attachment

      mission = attachment.mission
      return if @project.shipped_to_mission?(mission)
      payout_path = resolve_payout_path(mission)
      ack_time = (submission_guide_acknowledged && mission.submission_guide.present?) ? Time.current : nil

      Mission::Submission.create!(
        ship_event: ship_event,
        mission: mission,
        payout_path: payout_path,
        submission_guide_acknowledged_at: ack_time
      )
    end

    # A submission only skips rating (takes the fixed-prize path) when the
    # mission pays fixed stardust and the builder hasn't already claimed it.
    # Mirrors Mission#submissions_enter_rating?.
    def resolve_payout_path(mission)
      return "voting" unless mission.fixed_stardust_payout&.positive?
      return "voting" if current_user.completed_mission_ids.include?(mission.id)
      "static_prize"
    end

    def create_ysws_review(ship_event)
      Certification::YswsReviewCreator.new(
        ship_event: ship_event,
        user: current_user,
        project: @project
      ).call
    end

    def has_previous_approved_ships?(excluding_ship_event: nil) # this could be scoped. note that post:ship_event is source of truth for ship events, as ship certifications aren't made for each ship event
      if excluding_ship_event
        @project.posts
          .joins("INNER JOIN post_ship_events ON posts.postable_id = post_ship_events.id AND posts.postable_type = 'Post::ShipEvent'")
          .where(post_ship_events: { certification_status: "approved" })
          .where.not(post_ship_events: { id: excluding_ship_event.id })
          .exists?
      else
        @project.posts
          .joins("INNER JOIN post_ship_events ON posts.postable_id = post_ship_events.id AND posts.postable_type = 'Post::ShipEvent'")
          .where(post_ship_events: { certification_status: "approved" })
          .exists?
      end
    end
end
