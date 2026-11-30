require "test_helper"

class ProjectsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @owner = User.create!(slack_id: "U_PROJECT_OWNER", display_name: "owner", email: "owner@example.test")
    @owner.identities.create!(provider: "hack_club", uid: "hca_project_owner", access_token: "fake-token-project-owner")
    @viewer = User.create!(slack_id: "U_PROJECT_VIEWER", display_name: "viewer", email: "viewer@example.test")
    @project = Project.create!(title: "Forest Odyssey", description: "Explore a magical forest")
    @project.memberships.create!(user: @owner, role: :owner)
  end

  test "project creation is closed once Stardance ends" do
    sign_in @owner

    Project.stub(:shipping_closed?, true) do
      assert_no_difference "Project.count" do
        post projects_path, params: { project: { title: "Late Project" } }
      end
    end

    assert_redirected_to home_path
    assert_equal Project::CREATION_CLOSED_MESSAGE, flash[:alert]
  end

  test "ended banner shows once Stardance ends" do
    sign_in @owner

    Project.stub(:shipping_closed?, true) { get project_path(@project) }

    assert_select ".top-banner--ended", text: /Stardance has ended/
  end

  test "owner sees inline project editing form on show" do
    sign_in @owner

    get project_path(@project, editing: true)

    assert_response :success
    assert_select "form.project-show--editing[action=?]", project_path(@project)
    assert_select "input[name='project[title]'][value=?]", "Forest Odyssey"
    assert_select "textarea[name='project[description]']", text: "Explore a magical forest"
    assert_select "input[name='inline_project_show'][value='1']", 1
  end

  test "owner can update project from inline show form" do
    sign_in @owner

    patch project_path(@project), params: {
      inline_project_show: "1",
      project: {
        title: "Forest Odyssey DX",
        description: "A brighter forest",
        demo_url: "",
        repo_url: "",
        readme_url: "",
        ai_declaration: "Used AI to rubber-duck CSS."
      }
    }

    assert_redirected_to project_path(@project)
    @project.reload
    assert_equal "Forest Odyssey DX", @project.title
    assert_equal "A brighter forest", @project.description
    assert_equal "Used AI to rubber-duck CSS.", @project.ai_declaration
  end

  test "linking and unlinking a Hackatime key is recorded against the owner" do
    key = User::HackatimeProject.create!(user: @owner, name: "forest-odyssey")
    sign_in @owner

    patch project_path(@project), params: { project: { title: "Forest Odyssey", hackatime_project_ids: [ key.id ] } }

    assert_equal @project.id, key.reload.project_id

    patch project_path(@project), params: { project: { title: "Forest Odyssey", hackatime_project_ids: [ "" ] } }

    assert_nil key.reload.project_id

    changes = key.versions.where(event: "update").to_h { |version| [ version.changeset["project_id"], version.whodunnit ] }
    assert_equal @owner.id.to_s, changes[[ nil, @project.id ]], "the link is recorded against the owner"
    assert_equal @owner.id.to_s, changes[[ @project.id, nil ]], "the unlink is recorded against the owner"
  end

  test "deleting a draft project records each Hackatime key it released" do
    key = User::HackatimeProject.create!(user: @owner, name: "forest-odyssey")
    key.update_columns(project_id: @project.id)
    sign_in @owner

    delete project_path(@project)

    assert_nil key.reload.project_id
    version = PaperTrail::Version.find_by!(item_type: "User::HackatimeProject", item_id: key.id.to_s,
                                           event: "released_by_project_deletion")
    assert_equal [ @project.id, nil ], version.object_changes["project_id"]
    assert_equal @owner.id.to_s, version.whodunnit
  end

  test "non-owner sees read-only project shell" do
    sign_in @viewer

    get project_path(@project)

    assert_response :success
    assert_select "form.project-show--editing", 0
    assert_select ".project-show__title", text: "Forest Odyssey"
  end

  test "the ship link sends signed-out visitors to sign in and back" do
    get project_path(@project, ship: 1)

    assert_redirected_to root_path
    assert_equal project_path(@project, ship: 1), session[:return_to]
  end

  test "the ship link doesn't open the ship flow for non-members" do
    sign_in @viewer

    get project_path(@project, ship: 1)

    assert_response :success
    assert_select "[data-controller='open-dialog']", 0
  end

  test "the ship link lists what's missing when the project can't ship yet" do
    sign_in @owner

    get project_path(@project, ship: 1)

    assert_response :success
    assert_select "[data-controller='open-dialog']", 0
    assert_select "dialog.ship-prompt" do
      assert_select "li", text: "Link Hackatime so your time is tracked"
      assert_select "li", text: "Add a demo link so anyone can try your project"
    end
  end

  test "projects without the ship link don't show the missing list" do
    sign_in @owner

    get project_path(@project)

    assert_select "dialog.ship-prompt", 0
  end

  test "owner of empty project sees the onboarding welcome prompting a Hackatime link" do
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select ".project-show__onboarding"
    assert_select "#project-show-onboarding-title", text: "Welcome to your new project!"
    # The redesigned onboarding replaced the discrete GitHub/Hackatime setup
    # cards with a single contextual message; an owner with no Hackatime link is
    # nudged to connect it.
    assert_select ".project-show__onboarding-header-body", text: /Link Hackatime to start tracking your time/
  end

  test "owner with hackatime identity does not see hackatime setup card" do
    User::Identity.insert_all([
      {
        user_id: @owner.id,
        provider: "hackatime",
        uid: "hackatime-owner",
        created_at: Time.current,
        updated_at: Time.current
      }
    ])
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select ".project-show__onboarding"
    assert_select ".project-show__onboarding", { text: /Set up hour tracking with Hackatime/, count: 0 }
    assert_select ".project-show__onboarding form[action='/auth/hackatime']", 0
  end

  test "project with an attached mission is not prompted to browse missions" do
    mission = Mission.create!(
      slug: "rusty-frontend",
      name: "Rusty Frontend",
      description: "Learn the basics of Rust while building frontend for a simple website."
    )
    @project.mission_attachments.create!(mission: mission)
    sign_in @owner

    get project_path(@project)

    assert_response :success
    # The onboarding mission card was retired in the project-show redesign;
    # missions now surface via the discover rail. A project that already has a
    # mission attached should not render the "browse missions" prompt.
    assert_select "#mission-browse-modal", 0
  end

  test "non-owner does not see owner onboarding" do
    sign_in @viewer

    get project_path(@project)

    assert_response :success
    assert_select ".project-show__onboarding", 0
  end

  test "project with existing post does not show onboarding block" do
    fire_event = Post::FireEvent.create!(body: "This project is already active.")
    Post.create!(project: @project, user: @owner, postable: fire_event)
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select ".project-show__onboarding", 0
  end

  test "non-owner cannot update project" do
    sign_in @viewer

    patch project_path(@project), params: {
      inline_project_show: "1",
      project: { title: "Not yours" }
    }

    assert_response :forbidden
    assert_equal "Forest Odyssey", @project.reload.title
  end

  test "creates a hardware project with a stage" do
    sign_in @owner

    assert_difference -> { Project.count }, 1 do
      post projects_path, params: { project: { title: "Soldering rig", hardware_stage: "design" } }
    end

    project = Project.order(:created_at).last
    assert_equal "design", project.hardware_stage
    assert project.hardware?
  end

  test "owner can switch the hardware stage from the edit form" do
    @project.update!(hardware_stage: "design")
    sign_in @owner

    patch project_path(@project), params: {
      inline_project_show: "1",
      project: { hardware_stage: "build" }
    }

    assert_redirected_to project_path(@project)
    assert_equal "build", @project.reload.hardware_stage
  end

  test "owner can convert a software project to hardware from the edit form" do
    sign_in @owner
    assert_not @project.hardware?

    # Picking Hardware + a stage submits the stage radio value, which wins over
    # the empty hidden hardware_stage field that's always present.
    patch project_path(@project), params: {
      inline_project_show: "1",
      project: { hardware_stage: "design" }
    }

    assert_redirected_to project_path(@project)
    @project.reload
    assert_equal "design", @project.hardware_stage
    assert @project.hardware?
  end

  test "owner can convert a hardware project back to software from the edit form" do
    @project.update!(hardware_stage: "build")
    sign_in @owner

    # Selecting Software disables the stage radios, so only the empty hidden
    # hardware_stage field submits — clearing the column (normalized to nil).
    patch project_path(@project), params: {
      inline_project_show: "1",
      project: { hardware_stage: "" }
    }

    assert_redirected_to project_path(@project)
    @project.reload
    assert_nil @project.hardware_stage
    assert_not @project.hardware?
  end

  test "owner sees the type toggle set to Hardware with the stage revealed on hardware projects" do
    @project.update!(hardware_stage: "build")
    sign_in @owner

    get project_path(@project, editing: true)

    assert_response :success
    # Hardware selected in the type toggle...
    assert_select "input[name='project_type_selector'][value='hardware'][checked]"
    # ...and the stage section is revealed (not hidden) with Build active + enabled.
    assert_select "[data-project-type-target='stageSection'][hidden]", 0
    assert_select "input[name='project[hardware_stage]'][value='build'][checked]"
    assert_select "input[name='project[hardware_stage]'][value='build'][disabled]", 0
  end

  test "software project edit form defaults to Software with the stage toggle hidden" do
    sign_in @owner

    get project_path(@project, editing: true)

    assert_response :success
    # Software is selected by default; Hardware is not.
    assert_select "input[name='project_type_selector'][value='software'][checked]"
    assert_select "input[name='project_type_selector'][value='hardware'][checked]", 0
    # The stage section is present but hidden, and its radios disabled so they
    # don't submit. An empty hidden field clears hardware_stage instead.
    assert_select "[data-project-type-target='stageSection'][hidden]"
    assert_select "input[name='project[hardware_stage]'][value='design'][disabled]"
    assert_select "input[name='project[hardware_stage]'][checked]", 0
    assert_select "input[type='hidden'][name='project[hardware_stage]']"
  end

  test "locked software project shows Software as the selected type" do
    ship = Post::ShipEvent.new(body: "shipped", uploading_attachments: true)
    ActiveRecord::Base.transaction do
      ship.save!(validate: false)
      Post.create!(project: @project, user: @owner, postable: ship)
    end

    sign_in @owner

    get project_path(@project, editing: true)

    assert_response :success
    assert_select ".project-show__stage-choice-label--selected", text: "Software", count: 1
    assert_select ".project-show__stage-choice-label--selected", text: "Hardware", count: 0
  end

  test "locked hardware project shows Hardware as the selected type" do
    @project.update!(hardware_stage: "build")

    ship = Post::ShipEvent.new(body: "shipped", uploading_attachments: true)
    ActiveRecord::Base.transaction do
      ship.save!(validate: false)
      Post.create!(project: @project, user: @owner, postable: ship)
    end

    sign_in @owner

    get project_path(@project, editing: true)

    assert_response :success
    assert_select ".project-show__stage-choice-label--selected", text: "Hardware", count: 1
    assert_select ".project-show__stage-choice-label--selected", text: "Software", count: 0
  end

  test "new project dialog offers the hardware project option and stage chooser" do
    sign_in @owner

    get new_project_path

    assert_response :success
    assert_select "button.project-creation__blank-btn--hardware"
    assert_select ".project-creation__stage-option", 2
    assert_select "input[name='project[hardware_stage]'][value='design']"
    assert_select "input[name='project[hardware_stage]'][value='build']"
  end

  test "every create path on the new project dialog asks for a name first" do
    sign_in @owner

    get new_project_path

    assert_response :success
    # Nothing posts a placeholder title any more: each create form carries a
    # name prompt whose required input supplies project[title].
    assert_select "input[type='hidden'][name='project[title]']", 0
    assert_select "dialog.project-name-prompt input[name='project[title]'][required]",
                  minimum: 3
    # Software + both hardware stages open a prompt rather than submitting.
    assert_select "#name-prompt-software"
    assert_select "#name-prompt-hardware-design"
    assert_select "#name-prompt-hardware-build"
    assert_select "button.project-creation__blank-btn[type='button']"
    assert_select ".project-creation__stage-option[type='submit']", 0
  end

  test "the name prompt caps the title at the model's limit" do
    sign_in @owner

    get new_project_path

    assert_response :success
    assert_select "dialog.project-name-prompt input[name='project[title]'][maxlength=?]",
                  Project::TITLE_MAX_LENGTH.to_s
  end

  test "creating a project uses the name the builder typed" do
    sign_in @owner

    assert_difference -> { Project.count }, 1 do
      post projects_path, params: { project: { title: "Solar plant waterer" } }
    end

    assert_equal "Solar plant waterer", Project.order(:created_at).last.title
  end

  test "hardware project record launcher is locked until a Hackatime account is linked" do
    @project.update!(hardware_stage: "build")
    sign_in @owner # has a hack_club identity but no Hackatime identity

    get project_path(@project)

    assert_response :success
    # Shown in the actions area, but disabled and not yet linking out to Lapse.
    assert_select ".project-show__actions button[aria-disabled='true']", text: /Record a timelapse/
    assert_select ".project-show__actions a[href=?]", LapseService::APP_URL, 0
  end

  test "hardware project record launcher is enabled once a Hackatime account is linked" do
    @project.update!(hardware_stage: "build")
    User::Identity.insert_all([
      { user_id: @owner.id, provider: "hackatime", uid: "ht-proj-owner", created_at: Time.current, updated_at: Time.current }
    ])
    sign_in @owner

    HackatimeService.stub(:fetch_stats, { projects: {}, banned: false }) do
      get project_path(@project)
    end

    assert_response :success
    assert_select ".project-show__actions a[href=?]", LapseService::APP_URL
    assert_select ".project-show__actions button[aria-disabled='true']", text: /Record a timelapse/, count: 0
  end

  test "software project page has no record-a-timelapse launcher" do
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select "button", text: /Record a timelapse/, count: 0
  end

  test "the fund-request submit explains itself instead of a dead button" do
    @project.update!(hardware_stage: "design")
    sign_in @owner

    get project_path(@project)

    assert_response :success
    # Clickable by default: the BOM requirement is explained on submit, not by
    # a silently disabled button.
    assert_select "form.ship-modal__form[onsubmit='return fundingSubmit(this)']"
    assert_match(/function fundingSubmit/, response.body)
    # The acknowledgment check lives only in the Stimulus controller now.
    assert_no_match(/fundingActionItemsPending/, response.body)
  end

  test "review shortcut shows for a project certifier and no one else" do
    @project.update!(hardware_stage: "design")

    sign_in certifier
    get project_path(@project)
    assert_response :success
    assert_select "a.project-show__pill--review[href=?]",
                  admin_certification_hardware_review_path(@project),
                  text: "Review"

    sign_in @viewer
    get project_path(@project)
    assert_select "a.project-show__pill--review", 0
  end

  test "an earlier ship keeps its rating reasons after the project ships again" do
    Flipper.enable(:ship_event_payouts)
    first_ship = create_ship_with_locked_ratings(locked_at: 3.weeks.ago, payout: 120)
    second_ship = create_ship_with_locked_ratings(locked_at: 1.hour.ago)
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select "dialog#payout-review-modal-#{first_ship.id}"
    assert_select "dialog#payout-review-modal-#{second_ship.id}"
    assert_select "button", text: "View rating reasons →", count: 1
    assert_select "button", text: "Review payout →", count: 1
  ensure
    Flipper.disable(:ship_event_payouts)
  end

  test "a ship whose post has no user still shows its payout review" do
    Flipper.enable(:ship_event_payouts)
    ship = create_ship_with_locked_ratings(locked_at: 1.hour.ago)
    ship.post.update_columns(user_id: nil)
    sign_in @owner

    get project_path(@project)

    assert_response :success
    assert_select "dialog#payout-review-modal-#{ship.id}"
  ensure
    Flipper.disable(:ship_event_payouts)
  end

  private

  def create_ship_with_locked_ratings(locked_at:, payout: nil)
    ship_event = Post::ShipEvent.create!(body: "Ship it", uploading_attachments: true, certification_status: "approved", hours_at_ship: 1)
    Post.create!(project: @project, user: @owner, postable: ship_event)
    ship_event.update_columns(payout_basis_locked_at: locked_at, payout: payout)
    ship_event
  end

  def certifier
    @certifier ||= begin
      user = User.create!(
        slack_id: "U_PROJECT_CERTIFIER",
        display_name: "certifier",
        email: "certifier@example.test"
      )
      user.grant_role!(:project_certifier)
      user
    end
  end
end
