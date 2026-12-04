require "test_helper"

class Admin::Users::UnlimitedVotingsControllerTest < ActionDispatch::IntegrationTest
  include UserFactory

  setup do
    @user = create_user(slack_id: "U_UV_USER", display_name: "uv_user")
  end

  teardown do
    Flipper.disable(:unlimited_voting, @user)
  end

  test "a vote manager grants and removes unlimited voting with an audit trail" do
    manager = create_user(slack_id: "U_UV_MANAGER", display_name: "uv_manager")
    manager.grant_role!(:vote_manager)
    sign_in manager

    get admin_user_path(@user)
    assert_response :success
    assert_includes response.body, "Grant unlimited voting"

    post admin_user_unlimited_voting_path(@user)

    assert_redirected_to admin_user_path(@user)
    assert @user.unlimited_voting_granted?
    assert PaperTrail::Version.exists?(item_type: "User", item_id: @user.id, event: "unlimited_voting_granted", whodunnit: manager.id.to_s)

    delete admin_user_unlimited_voting_path(@user)

    assert_not @user.unlimited_voting_granted?
    assert PaperTrail::Version.exists?(item_type: "User", item_id: @user.id, event: "unlimited_voting_removed", whodunnit: manager.id.to_s)
  end

  test "a vote manager can't touch other feature flags" do
    manager = create_user(slack_id: "U_UV_MANAGER2", display_name: "uv_manager2")
    manager.grant_role!(:vote_manager)
    sign_in manager

    post admin_user_feature_flags_path(@user), params: { feature: :shop_unlocked }

    assert_not Flipper.enabled?(:shop_unlocked, @user)
  end

  test "fraud staff can't grant unlimited voting" do
    fraud = create_user(slack_id: "U_UV_FRAUD", display_name: "uv_fraud")
    fraud.grant_role!(:fraud_dept)
    sign_in fraud

    post admin_user_unlimited_voting_path(@user)

    assert_not @user.unlimited_voting_granted?
  end
end
