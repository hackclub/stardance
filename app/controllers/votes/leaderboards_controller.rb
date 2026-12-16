class Votes::LeaderboardsController < ApplicationController
  def show
    authorize Vote, :leaderboard?

    @leaderboard = Vote::Leaderboard.new(from: params[:from], to: params[:to])
    @voters = @leaderboard.voters.to_a
  end
end
