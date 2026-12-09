require "test_helper"

class Admin::FinalityControllerTest < ActionDispatch::IntegrationTest
  setup do
    Flipper.enable(Finality::FEATURE_FLAG)

    @admin = create_user(slack_id: "U_FINALITY_ADMIN", display_name: "finality_admin")
    @admin.grant_role!(:admin)
    @owner = create_user(slack_id: "U_FINALITY_OWNER", display_name: "finality_owner")

    project = Project.create!(title: "Finality page project")
    Project::Membership.create!(project: project, user: @owner, role: :owner)
    @ship_event = Post::ShipEvent.create!(body: "Ship it", uploading_attachments: true, certification_status: "approved")
    shipped_at = Time.utc(2026, 10, 27, 16)
    Post.create!(project: project, user: @owner, postable: @ship_event, created_at: shipped_at, updated_at: shipped_at)
    @ship_event.update_columns(payout: 100)
  end

  teardown do
    Flipper.disable(Finality::FEATURE_FLAG)
  end

  test "admin sees every ship in the window" do
    sign_in @admin

    get admin_finality_path

    assert_response :success
    assert_select "td", text: "Finality page project"
    assert_select ".finality-draw", count: 1
    assert_select "form[action=?]", freeze_pool_admin_finality_path
    assert_select "button", text: "Sync to Airtable", count: 0
  end

  test "draw controls are real admin forms even outside development" do
    sign_in @admin
    get admin_finality_path

    assert_response :success
    assert_select ".finality-draw", count: 1
    assert_select ".finality-draw form[action=?]", roll_admin_finality_path
    assert_select ".finality-draw__eyebrow", text: /private results/
    assert_select ".finality-draw", text: /fictional|demo_shipper/, count: 0
  end

  test "admin can award missing bonuses, and the run is audited" do
    sign_in @admin

    assert_difference -> { @owner.ledger_entries.where(created_by: Finality::BONUS_CREATED_BY).count }, 1 do
      assert_difference -> { PaperTrail::Version.where(event: "finality_bonus_award").count }, 1 do
        post award_admin_finality_path
      end
    end

    assert_redirected_to admin_finality_path
    assert_equal 8, Finality.bonus_entry(@ship_event.reload).amount
  end

  test "non-admins cannot open the page" do
    sign_in @owner

    get admin_finality_path

    assert_response :not_found
  end

  test "non-admins cannot freeze, roll or reroll by posting directly" do
    sign_in @owner
    assert_no_difference [ "Finality::RaffleDraw.count", "Finality::RaffleSelection.count" ] do
      post freeze_pool_admin_finality_path
      assert_response :not_found
      post roll_admin_finality_path, params: { prize_key: "vip" }
      assert_response :not_found
      post reroll_admin_finality_path, params: { selection_id: 1, reason: "Try" }
      assert_response :not_found
      post reroll_unverified_admin_finality_path, params: { prize_key: "vip" }
      assert_response :not_found
      post create_prize_orders_admin_finality_path, params: { prize_key: "vip", shop_item_id: shop_items(:one).id }
      assert_response :not_found
    end
  end

  test "admin saves selections, sees contact details after reload and rerolls with audit history" do
    sign_in @admin
    others = 3.times.map do |i|
      person = create_user(slack_id: "U_REPLACEMENT_#{i}", display_name: "replacement_#{i}", hca_linked: false)
      ship = Post::ShipEvent.create!(body: "Another test ship", uploading_attachments: true, certification_status: "approved")
      Post.create!(project: @ship_event.project, user: person, postable: ship, created_at: @ship_event.post.created_at)
      person
    end
    @ship_event.update!(certification_status: "pending")
    travel_to Finality.window.end + 1.day do
      get admin_finality_path
      assert_select "form[action=?] button:not([disabled])", freeze_pool_admin_finality_path
      post freeze_pool_admin_finality_path
      assert_redirected_to admin_finality_path
      post roll_admin_finality_path, params: { prize_key: "vip" }
      assert_redirected_to admin_finality_path(prize: "vip")
      selected = Finality::RaffleDraw.current.selections.active.first
      get admin_finality_path(prize: "vip")
      assert_response :success
      assert_select ".finality-draw__contact a[href=?]", "mailto:#{selected.user.email}"

      reason = "Reviewed prior offenses <script>alert('x')</script>"
      post reroll_admin_finality_path, params: { selection_id: selected.id, reason: reason }
      assert_redirected_to admin_finality_path(prize: "vip")
      get admin_finality_path(prize: "vip")
      assert_response :success
      assert_select ".finality-draw__history", text: /Reviewed prior offenses/
      assert_select ".finality-draw__history script", count: 0
      assert_equal @admin.id.to_s, selected.reload.versions.last.whodunnit

      Flipper.enable(Finality::RAFFLE_FEATURE_FLAG)
      get finality_raffle_path
      assert_response :success
      assert_select ".finality-draw, .finality-draw__history", count: 0
      [ @owner, *others ].each { |person| assert_not_includes response.body, person.email }
      assert_not_includes response.body, "Reviewed prior offenses"
    end
  ensure
    Flipper.disable(Finality::RAFFLE_FEATURE_FLAG)
  end

  test "drawn participants show current reviews for only their frozen entries" do
    sign_in @admin
    second_ship = Post::ShipEvent.create!(body: "Second ship", uploading_attachments: true, certification_status: nil)
    Post.create!(project: @ship_event.project, user: @owner, postable: second_ship, created_at: @ship_event.post.created_at)

    travel_to Finality.window.end + 1.day do
      post freeze_pool_admin_finality_path
      post roll_admin_finality_path, params: { prize_key: "vip" }
      later_ship = Post::ShipEvent.create!(body: "Outside the frozen pool", uploading_attachments: true, certification_status: "approved")
      Post.create!(project: @ship_event.project, user: @owner, postable: later_ship, created_at: @ship_event.post.created_at)

      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__contact .badge", text: "1 approved · 1 awaiting review"
      assert_select ".finality-draw__winner-status--pending", text: "Not reviewed yet", count: 1

      second_ship.update!(certification_status: "pending")
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--pending", text: "Not reviewed yet", count: 1

      second_ship.update!(certification_status: "approved")
      later_ship.update!(certification_status: "rejected")
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--valid", text: "Valid winner", count: 1

      @owner.update!(banned: true)
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--invalid", text: "Invalid winner", count: 1
      @owner.update!(banned: false)

      second_ship.update!(certification_status: "rejected")
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--invalid", text: "Invalid winner", count: 1

      @ship_event.update!(certification_status: "pending")
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--invalid", text: "Invalid winner", count: 1

      [ @ship_event, second_ship ].each { |ship| ship.update!(certification_status: "rejected") }
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__contact .badge", text: "2 entries rejected"

      @ship_event.update!(certification_status: "approved")
      second_ship.update!(certification_status: "misfiled")
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__winner-status--invalid", text: "Invalid winner", count: 1

      second_ship.post.destroy!
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__history .badge", text: /1 approved · 1 removed/
      assert_select ".finality-draw__winner-status--invalid", text: "Invalid winner", count: 1
    end
  end

  test "admin gets a useful message when drawing before pool preparation" do
    sign_in @admin
    post roll_admin_finality_path, params: { prize_key: "vip" }
    assert_redirected_to admin_finality_path(prize: "vip")
    assert_match(/Freeze the raffle entry pool/, flash[:alert])
  end

  test "admin can keep valid winners and reroll the rest with visible history" do
    sign_in @admin
    travel_to Finality.window.end + 1.day do
      post freeze_pool_admin_finality_path
      post roll_admin_finality_path, params: { prize_key: "vip" }
      @ship_event.update!(certification_status: "pending")

      get admin_finality_path(prize: "vip")
      assert_select "form[action=?] button:not([disabled])", reroll_unverified_admin_finality_path, text: "Keep valid winners & reroll others"
      post reroll_unverified_admin_finality_path, params: { prize_key: "vip" }

      assert_redirected_to admin_finality_path(prize: "vip")
      assert_match(/1 invalid or unreviewed winners removed/, flash[:notice])
      assert_match(/2 spots remain empty/, flash[:notice])
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__history", text: /Valid-winners-only reroll: not reviewed yet/
      assert_select ".finality-draw__contact", count: 0
    end
  end

  test "bulk reroll handles missing pool and invalid prize" do
    sign_in @admin
    post reroll_unverified_admin_finality_path, params: { prize_key: "vip" }
    assert_redirected_to admin_finality_path(prize: "vip")
    assert_match(/Freeze the raffle entry pool/, flash[:alert])

    travel_to Finality.window.end + 1.day do
      post freeze_pool_admin_finality_path
      post reroll_unverified_admin_finality_path, params: { prize_key: "made-up" }
      assert_match(/Choose a valid prize/, flash[:alert])
    end
  end

  test "admin creates free prize orders in the normal fulfillment queue and sees order links" do
    item = shop_items(:one)
    item.update!(name: "Raffle prize", description: "Prize", type: "ShopItem::SpecialFulfillmentItem", ticket_cost: 500, enabled: true)
    sign_in @admin
    travel_to Finality.window.end + 1.day do
      post freeze_pool_admin_finality_path
      post roll_admin_finality_path, params: { prize_key: "vip" }
      get admin_finality_path(prize: "vip")
      assert_select "form[action=?] select[name=shop_item_id]", create_prize_orders_admin_finality_path
      assert_select "button[type=submit]:not([disabled])", text: "Create free prize orders (1)"

      HCAService.stub(:identity!, { "addresses" => [ { "country" => "US", "primary" => true } ] }) do
        assert_difference "ShopOrder.count", 1 do
          post create_prize_orders_admin_finality_path, params: { prize_key: "vip", shop_item_id: item.id }
        end
      end
      assert_redirected_to admin_finality_path(prize: "vip")
      assert_match(/1 free prize orders created/, flash[:notice])
      order = Finality::RaffleDraw.current.selections.sole.shop_order
      assert order.awaiting_periodical_fulfillment?
      assert_equal 0, order.frozen_item_price
      get admin_finality_path(prize: "vip")
      assert_select ".finality-draw__contact a[href=?]", admin_shop_order_path(order)
      assert_select "button[type=submit][disabled]", text: "Create free prize orders (0)"
      assert_no_difference "ShopOrder.count" do
        post create_prize_orders_admin_finality_path, params: { prize_key: "vip", shop_item_id: item.id }
      end
    end
  end

  test "prize order errors return to the selected prize without creating orders" do
    sign_in @admin
    post create_prize_orders_admin_finality_path, params: { prize_key: "vip" }
    assert_redirected_to admin_finality_path(prize: "vip")
    assert_match(/Freeze the raffle entry pool/, flash[:alert])
    travel_to Finality.window.end + 1.day do
      post freeze_pool_admin_finality_path
      post create_prize_orders_admin_finality_path, params: { prize_key: "vip" }
      assert_redirected_to admin_finality_path(prize: "vip")
      assert_match(/Choose an enabled shop item/, flash[:alert])
    end
  end

  test "copy list contains only current valid winners with Slack IDs for the selected prize" do
    sign_in @admin
    states = %w[approved pending rejected banned unlinked rerolled other_prize]
    candidates = states.map do |state|
      person = create_user(slack_id: "U_COPY_#{state.upcase}", display_name: "copy_#{state}", hca_linked: false)
      ship = Post::ShipEvent.create!(body: "Copy list ship", uploading_attachments: true, certification_status: "approved")
      Post.create!(project: @ship_event.project, user: person, postable: ship, created_at: @ship_event.post.created_at)
      [ person, ship, state ]
    end

    travel_to Finality.window.end + 1.day do
      draw = Finality::RaffleDraw.freeze_pool!(actor: @admin)
      # Create in reverse slot order to verify the clipboard follows displayed slots.
      draw.selections.create!(user: @owner, selected_by: @admin, prize_key: "kennedy", slot: 10, entry_count: 1, pool_entry_count: 8)
      candidates.each_with_index do |(person, ship, state), index|
        selection = draw.selections.create!(user: person, selected_by: @admin,
                                           prize_key: state == "other_prize" ? "vip" : "kennedy",
                                           slot: state == "other_prize" ? 1 : index + 1, entry_count: 1, pool_entry_count: 8)
        ship.update!(certification_status: state) if state.in?(%w[pending rejected])
        person.update!(banned: true) if state == "banned"
        person.update!(slack_id: nil) if state == "unlinked"
        selection.update!(voided_at: Time.current, voided_by: @admin, void_reason: "Replaced") if state == "rerolled"
      end

      get admin_finality_path(prize: "kennedy")
      assert_response :success
      assert_select "button[data-copy-text-value]:not([disabled])", text: "Copy valid winners' Slack IDs (2)" do |buttons|
        assert_equal "U_COPY_APPROVED\n#{@owner.slack_id}", buttons.sole["data-copy-text-value"]
        assert_equal "click->copy#copy", buttons.sole["data-action"]
      end

      get admin_finality_path(prize: "vip")
      assert_select "button[data-copy-text-value=?]:not([disabled])", "U_COPY_OTHER_PRIZE", count: 1

      get admin_finality_path(prize: "xbox")
      assert_select "button[data-copy-text-value=''][disabled]", text: "Copy valid winners' Slack IDs (0)"
    end
  end
end
