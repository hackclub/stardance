class Admin::UserPolicy < ApplicationPolicy
  def index?
    user&.admin? || user&.fraud_dept? || user&.helper? || user&.nda_helper? || user&.vote_manager?
  end

  def show?
    index?
  end

  def update?
    user&.admin? || user&.fraud_dept?
  end

  def impersonate?
    return false unless user&.admin? || user&.super_admin?
    return false if user.id == record.id
    return false if record.admin? && !user.super_admin?

    true
  end

  def stop_impersonating?
    user&.admin? || user&.super_admin?
  end

  def manage_roles?
    user&.admin? || user&.super_admin?
  end

  def ban?
    user&.admin? || user&.fraud_dept?
  end

  def manage_feature_flags?
    user&.admin?
  end

  def manage_certificate_eligibility?
    user&.admin?
  end

  def sync_hackatime?
    user&.admin? || user&.fraud_dept?
  end

  def refresh_verification?
    user&.admin? || user&.fraud_dept?
  end

  def reject_orders?
    user&.admin? || user&.fraud_dept?
  end

  def adjust_balance?
    return false unless user&.admin? || user&.fraud_dept?
    return false if protected_role?

    true
  end

  def cancel_grants?
    user&.admin? || user&.fraud_dept?
  end

  def set_vote_balance?
    user&.admin? || user&.fraud_dept?
  end

  def manage_unlimited_voting?
    user&.admin? || user&.vote_manager?
  end

  def manage_ysws_override?
    user&.admin? || user&.fraud_dept?
  end

  def unlock_shop?
    user&.admin?
  end

  def allow_post_close_shipping?
    user&.admin?
  end

  # Narrower than the other fraud actions on purpose: this decides whether
  # someone gets paid, so it sits with approving payout runs rather than with
  # working the queue.
  def manage_fraud_review_payouts?
    user&.admin?
  end

  # Deliberately wider than the other write actions: helpers work the support
  # queue where a wrongly missed streak day is reported, and a credited day
  # hands out nothing but a sticker.
  def credit_streak_days?
    user&.admin? || user&.helper?
  end

  def view_votes?
    user&.admin? || user&.helper? || user&.nda_helper? || user&.vote_manager?
  end

  def view_order_full_details?
    user&.admin? || user&.fraud_dept? || user&.fulfillment_person? || user&.shop_manager?
  end

  def view_rejection_reason?
    view_order_full_details? || user&.helper?
  end

  # Fraud reviewers judge an order partly on what it costs to fulfill, so the
  # roles that can work the fraud queue see the figure too.
  def view_usd_cost?
    user&.admin? || user&.fulfillment_person? || user&.shop_manager? ||
      user&.fraud_lead? || user&.fraud_dept?
  end

  def shop_order_action?
    user&.admin? || user&.fraud_dept?  || user&.fulfillment_person?
  end
  def view_fulfillment_info?
    user&.admin? || user&.fulfillment_person?
  end
  def view_email?
    user&.admin? || user&.fraud_dept?  || user&.fulfillment_person?
  end

  def view_internal_notes?
    user&.admin? || user&.fraud_dept?  || user&.fulfillment_person?
  end

  def audit_log?
    user&.admin? || user&.fraud_dept?
  end

  def unlink_identity?
    user&.admin?
  end

  private

  def protected_role?
    return false if user.has_role?(:super_admin) || user.has_role?(:admin)
    return true if record == user

    if user.has_role?(:fraud_dept)
      return true if record.has_role?(:admin) || record.has_role?(:super_admin)
    end

    [ :admin, :super_admin, :fraud_dept ].any? { |role| user.has_role?(role) && record.has_role?(role) }
  end
end
