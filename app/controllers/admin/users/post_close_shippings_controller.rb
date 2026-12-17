class Admin::Users::PostCloseShippingsController < Admin::ApplicationController
  before_action :set_user

  def create
    authorize @user, :allow_post_close_shipping?

    Flipper.enable(:post_close_shipping, @user)
    log_change("post_close_shipping_granted", [ "closed", "allowed" ])

    flash[:notice] = "#{@user.display_name} can now ship after Stardance has ended."
    redirect_to admin_user_path(@user)
  end

  def destroy
    authorize @user, :allow_post_close_shipping?

    Flipper.disable(:post_close_shipping, @user)
    log_change("post_close_shipping_removed", [ "allowed", "closed" ])

    flash[:notice] = "Removed post-close shipping from #{@user.display_name}."
    redirect_to admin_user_path(@user)
  end

  private

  def set_user
    @user = User.find(params[:user_id])
  end

  def log_change(event, status)
    ::PaperTrail::Version.create!(
      item_type: "User",
      item_id: @user.id,
      event: event,
      whodunnit: current_user.id.to_s,
      object_changes: { post_close_shipping: status }.to_json
    )
  end
end
