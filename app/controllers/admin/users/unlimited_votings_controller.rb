class Admin::Users::UnlimitedVotingsController < Admin::ApplicationController
  before_action :set_user

  def create
    authorize @user, :manage_unlimited_voting?

    Flipper.enable(:unlimited_voting, @user)
    log_change("unlimited_voting_granted", [ "capped", "unlimited" ])

    flash[:notice] = "Granted unlimited voting to #{@user.display_name}."
    redirect_to admin_user_path(@user)
  end

  def destroy
    authorize @user, :manage_unlimited_voting?

    Flipper.disable(:unlimited_voting, @user)
    log_change("unlimited_voting_removed", [ "unlimited", "capped" ])

    flash[:notice] = "Removed unlimited voting from #{@user.display_name}."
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
      object_changes: { unlimited_voting: status }.to_json
    )
  end
end
