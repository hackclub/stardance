require "test_helper"

class ProjectShippingClosedRequirementTest < ActiveSupport::TestCase
  setup do
    @project = Project.create!(title: "last minute", description: "d")
    @ends_at = Time.find_zone!("America/New_York").local(2026, 11, 1, 12)
    Rails.application.config.stardance_ships_close_at = @ends_at
  end

  teardown do
    Rails.application.config.stardance_ships_close_at = nil
    Flipper.disable(:post_close_shipping)
  end

  test "shipping_open requirement passes before noon ET Sunday" do
    travel_to(@ends_at - 1.minute) do
      assert requirement[:passed]
    end
  end

  test "shipping_open requirement fails from noon ET Sunday" do
    travel_to(@ends_at + 1.second) do
      refute requirement[:passed]
      refute @project.shippable?
      assert_equal Project::SHIPPING_CLOSED_MESSAGE, @project.ship_blocker_message
    end
  end

  test "shipping_open requirement passes after the deadline when the owner has post-close shipping" do
    owner = create_user(slack_id: "U_PCS_OWNER", display_name: "pcs_owner")
    @project.memberships.create!(user: owner, role: :owner)
    Flipper.enable(:post_close_shipping, owner)

    travel_to(@ends_at + 1.second) do
      assert requirement[:passed]
      assert Project.shipping_closed?
      refute @project.shipping_closed?
    end
  end

  test "ships never close when no close time is set" do
    Rails.application.config.stardance_ships_close_at = nil

    travel_to(@ends_at + 1.year) do
      assert requirement[:passed]
    end
  end

  private
    def requirement = @project.shipping_requirements.find { |r| r[:key] == :shipping_open }
end
