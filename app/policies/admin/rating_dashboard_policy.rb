class Admin::RatingDashboardPolicy < ApplicationPolicy
  def show? = user&.admin? || user&.vote_manager?
end
