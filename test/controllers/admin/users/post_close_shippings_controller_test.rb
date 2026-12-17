require "test_helper"

class Admin::Users::PostCloseShippingsControllerTest < ActionDispatch::IntegrationTest
  include UserFactory

  setup do
    @admin = create_user(slack_id: "U_PCS_ADMIN", display_name: "pcs_admin")
    @admin.grant_role!(:admin)
    @user = create_user(slack_id: "U_PCS_USER", display_name: "pcs_user")
  end

  teardown do
    Flipper.disable(:post_close_shipping)
  end

  test "an admin allows and removes post-close shipping with an audit trail" do
    sign_in @admin

    post admin_user_post_close_shipping_path(@user)

    assert_redirected_to admin_user_path(@user)
    assert Flipper.enabled?(:post_close_shipping, @user)
    assert PaperTrail::Version.exists?(item_type: "User", item_id: @user.id, event: "post_close_shipping_granted", whodunnit: @admin.id.to_s)

    delete admin_user_post_close_shipping_path(@user)

    assert_not Flipper.enabled?(:post_close_shipping, @user)
    assert PaperTrail::Version.exists?(item_type: "User", item_id: @user.id, event: "post_close_shipping_removed", whodunnit: @admin.id.to_s)
  end

  test "fraud staff can't allow post-close shipping" do
    fraud = create_user(slack_id: "U_PCS_FRAUD", display_name: "pcs_fraud")
    fraud.grant_role!(:fraud_dept)
    sign_in fraud

    post admin_user_post_close_shipping_path(@user)

    assert_not Flipper.enabled?(:post_close_shipping, @user)
  end
end
