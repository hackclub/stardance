require "test_helper"

class Votes::LeaderboardsControllerTest < ActionDispatch::IntegrationTest
  include VotingFactory

  setup do
    @granted = create_voting_user
    @member = create_voting_user
    @regular = create_voting_user
    Flipper.enable(:unlimited_voting, @granted)
  end

  teardown do
    Flipper.disable(:unlimited_voting, @granted)
  end

  test "ranks unlimited voters by their standing ratings in the range" do
    2.times { cast_vote(@member) }
    cast_vote(@granted)
    cast_vote(@granted).update!(discarded: true)
    cast_vote(@granted, created_at: 10.days.ago)
    cast_vote(@regular)

    sign_in @granted
    with_voter_channel(@member) { get votes_leaderboard_path }

    assert_response :success
    names = css_select(".leaderboard-row__name-link").map { |link| link.text.strip }
    assert_equal [ @member.display_name, @granted.display_name ], names
    assert_equal %w[2 1], css_select(".leaderboard-row__score-value").map { |value| value.text.strip }
  end

  test "counts older ratings when the range covers them" do
    cast_vote(@granted, created_at: 10.days.ago)

    sign_in @granted
    with_voter_channel { get votes_leaderboard_path, params: { from: 14.days.ago.to_date.iso8601, to: Date.current.iso8601 } }

    assert_select ".leaderboard-row__score-value", text: "1"
  end

  test "voters without unlimited voting can't see it" do
    sign_in @regular
    with_voter_channel { get votes_leaderboard_path }

    assert_response :forbidden
  end

  test "vote managers can see it" do
    @regular.grant_role!(:vote_manager)
    sign_in @regular
    with_voter_channel { get votes_leaderboard_path }

    assert_response :success
  end

  private

  def with_voter_channel(*members, &)
    Vote::VoterChannel.stub(:member_ids, members.map(&:slack_id), &)
  end

  def cast_vote(voter, created_at: Time.current)
    Vote.create!(
      user: voter,
      project: (ship_event = create_voteable_ship_event).project,
      ship_event: ship_event,
      reason: "Strong implementation details with clear progress and thoughtful trade offs.",
      originality_score: 6,
      technical_score: 6,
      usability_score: 6,
      storytelling_score: 6,
      created_at: created_at
    )
  end
end
