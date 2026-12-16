require "test_helper"

class LeaderboardControllerTest < ActionDispatch::IntegrationTest
  test "renders the stardust leaderboard" do
    get leaderboard_path

    assert_response :success
    assert_select ".leaderboard-section__title", text: "Current Balance"
  end
end
