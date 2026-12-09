require "test_helper"

class Admin::RatingDashboardPolicyTest < ActiveSupport::TestCase
  self.fixture_table_names = []

  test "admins can view the rating dashboard" do
    assert Admin::RatingDashboardPolicy.new(create_role_user("admin", :admin), :rating_dashboard).show?
  end

  test "vote managers can view the rating dashboard" do
    assert Admin::RatingDashboardPolicy.new(create_role_user("manager", :vote_manager), :rating_dashboard).show?
  end

  test "other staff cannot view the rating dashboard" do
    refute Admin::RatingDashboardPolicy.new(create_role_user("helper", :helper), :rating_dashboard).show?
    refute Admin::RatingDashboardPolicy.new(create_role_user("certifier", :project_certifier), :rating_dashboard).show?
  end

  test "other users cannot view the rating dashboard" do
    user = create_user(slack_id: "U_RATING_POLICY_USER", display_name: "rating_policy_user")

    refute Admin::RatingDashboardPolicy.new(user, :rating_dashboard).show?
  end

  private

  def create_role_user(label, role)
    user = create_user(slack_id: "U_RATING_POLICY_#{label.upcase}", display_name: "rating_policy_#{label}")
    user.grant_role!(role)
    user
  end
end
