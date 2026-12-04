# Members of #stardance-voters get unlimited voting. The channel is private, so
# the Slack bot has to be a member for the lookup to see anyone.
class Vote::VoterChannel
  CHANNEL_ID = "C0CMZRFREA3" # stardance-voters
  CACHE_KEY = "vote/voter_channel/member_ids"
  CACHE_TTL = 10.minutes

  def self.member?(slack_id)
    slack_id.present? && member_ids.include?(slack_id)
  end

  # A failed lookup raises out of the fetch block, so it isn't cached and the
  # next request tries Slack again.
  def self.member_ids
    token = Slack.config.token
    return [] if token.blank?

    Rails.cache.fetch(CACHE_KEY, expires_in: CACHE_TTL) do
      ids = []
      Slack::Web::Client.new(token: token).conversations_members(channel: CHANNEL_ID, limit: 1000) { |page| ids.concat(page.members) }
      ids
    end
  rescue Slack::Web::Api::Errors::SlackError, Faraday::Error => e
    Rails.logger.warn("Vote::VoterChannel lookup failed: #{e.message}")
    []
  end
end
