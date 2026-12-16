# Ranks unlimited voters by the ratings they cast between two dates, so the
# #stardance-voters crew can be rewarded. Discarded and flag-accepted votes
# don't count. Defaults to the last week.
class Vote::Leaderboard
  DEFAULT_DAYS = 7

  attr_reader :from, :to

  def initialize(from: nil, to: nil)
    @to = parse_date(to) || Date.current
    @from = parse_date(from) || @to - (DEFAULT_DAYS - 1).days
    @from, @to = @to, @from if @from > @to
  end

  # Users with a vote_count attribute, most ratings first; ties go to whoever
  # reached their count first.
  def voters
    User.unlimited_voters
      .where(banned: false)
      .joins(:votes)
      .merge(Vote.undiscarded.where(created_at: from.beginning_of_day..to.end_of_day))
      .group(:id)
      .select("users.*", "COUNT(votes.id) AS vote_count")
      .order("vote_count DESC", Arel.sql("MAX(votes.created_at) ASC"))
  end

  private

  def parse_date(value)
    Date.iso8601(value) if value.present?
  rescue Date::Error
    nil
  end
end
