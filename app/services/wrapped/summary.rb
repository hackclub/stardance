# frozen_string_literal: true

# All-time recap of one user's activity. Everything is read from existing
# records — the ledger is the source of truth for stardust, so ship payouts are
# matched back to their projects through the ship event's post.
class Wrapped::Summary
  ORDER_TYPE = "ShopOrder"
  CACHE_KEY = "wrapped/summary/v1".freeze
  CACHE_TTL = 30.minutes
  CACHE_RACE_TTL = 10.seconds
  LEADERBOARD_CACHE_KEY = "wrapped/leaderboard/v1".freeze
  LEADERBOARD_CACHE_TTL = 10.minutes
  PROJECT_FIELDS = %i[id title shipped_at ship_status duration_seconds marked_fire_at].freeze

  CATEGORY_LABELS = LedgerEntry::CATEGORIES.transform_values { |details| details[:label] }
                                            .merge("reviewer" => "Reviewer / GOI bonuses")
                                            .freeze

  attr_reader :user

  def initialize(user)
    @user = user
  end

  def total_earned = payload[:total_earned]

  def total_spent = payload[:total_spent]

  def balance = payload[:balance]

  def categories = payload[:categories]

  def biggest_haul = payload[:biggest_haul]

  def streak = payload[:streak]

  def activity_graph
    @activity_graph ||= begin
      dates = StreakActivity::CALENDAR_FIRST_MONTH.beginning_of_week(:sunday)..StreakActivity::CALENDAR_LAST_MONTH.end_of_month.end_of_week(:sunday)
      records_by_date = activity_records.index_by { |record| record[:date] }
      completed = completed_dates

      {
        active_days: activity_records.count { |record| record[:seconds].positive? || record[:completed] },
        total_seconds: activity_records.sum { |record| record[:seconds] },
        days: dates.map do |date|
          record = records_by_date[date]
          {
            date: date,
            seconds: record&.dig(:seconds) || 0,
            level: activity_level(record),
            sticky: sticky_run?(date),
            completed: completed.include?(date)
          }
        end
      }
    end
  end

  # A single source of truth for the deck: the view uses this for the dots and
  # the slide partial uses it to number itself.
  def slide_labels
    @slide_labels ||= begin
      labels = [ "Intro", "Earned", "Spent" ]
      labels << "Biggest purchase" if biggest_purchase
      labels.concat([ "Devlogs", "Devlog breakdown" ])
      labels << "Most time" if most_time_project
      labels << "Streaks"
      labels << "Leaderboard" if leaderboard[:rank]
      labels << "Projects"
      labels << "Super Stars" if superstars.any?
      labels << "Best ship" if best_project
      labels << "Stardust per hour" if efficiency_project
      labels << "Virality" if virality_projects.any?
      labels.concat([ "Votes", "Reports", "Achievements", "Missions", "Shop", "Finale" ])
      labels
    end
  end

  # 1-based deck position of a slide, used by the slide/slide-header partials
  # to number themselves. Looked up from a hash so 18 slides don't rescan the
  # labels array twice apiece.
  def slide_number(label)
    @slide_numbers ||= slide_labels.each_with_index.to_h
    @slide_numbers.fetch(label) + 1
  end

  def devlog_projects
    @devlog_projects ||= begin
      titles = project_records.to_h { |project| [ project[:id], project[:title] ] }
      payload[:devlog_stats].filter_map do |project_id, stats|
        title = titles[project_id]
        next unless title

        { id: project_id, title: title, count: stats[:count], hours: stats[:hours] }
      end.sort_by { |project| [ -project[:count], -project[:hours], project[:title] ] }
    end
  end

  def total_devlogs = devlog_projects.sum { |project| project[:count] }

  def total_devlog_hours = devlog_projects.sum { |project| project[:hours] }

  def most_time_project
    project = devlog_projects.max_by { |item| item[:hours] }
    project if project&.dig(:hours)&.positive?
  end

  def shipped_projects
    @shipped_projects ||= begin
      payouts = payload[:ship_payouts]
      virality = payload[:virality]

      project_records.filter_map do |project|
        next unless project[:shipped_at].present? || (project[:ship_status].present? && project[:ship_status] != "draft")

        payout = payouts.fetch(project[:id], {})
        virality_amount = virality.fetch(project[:id], 0)
        ship_stardust = payout[:stardust] || 0
        hours = project[:duration_seconds].to_f / 1.hour
        total_stardust = ship_stardust + virality_amount
        {
          id: project[:id],
          title: project[:title],
          hours: hours,
          stardust: ship_stardust,
          virality: virality_amount,
          total_stardust: total_stardust,
          stardust_per_hour: hours.positive? ? total_stardust.to_f / hours : nil,
          multiplier: payout[:multiplier]
        }
      end.sort_by { |project| [ -project[:total_stardust], -project[:stardust], project[:title] ] }
    end
  end

  def total_hours = shipped_projects.sum { |project| project[:hours] }

  def best_project
    project = shipped_projects.first
    project if project&.dig(:total_stardust)&.positive?
  end

  def efficiency_project
    @efficiency_project ||= shipped_projects
                            .select { |project| project[:stardust_per_hour]&.positive? }
                            .max_by { |project| project[:stardust_per_hour] }
  end

  def superstars
    @superstars ||= project_records
                    .select { |project| project[:marked_fire_at].present? }
                    .sort_by { |project| project[:marked_fire_at] }
                    .map { |project| { id: project[:id], title: project[:title], date: project[:marked_fire_at] } }
  end

  def virality_projects
    @virality_projects ||= begin
      virality = payload[:virality]
      return [] if virality.empty?

      titles = project_records.to_h { |project| [ project[:id], project[:title] ] }
      virality.filter_map do |project_id, amount|
        title = titles[project_id]
        { id: project_id, title: title, virality: amount } if title
      end.sort_by { |project| [ -project[:virality], project[:title] ] }
    end
  end

  def orders = payload[:orders]

  def orders_count = orders.size

  def biggest_purchase
    @biggest_purchase ||= orders.select { |order| order[:amount].to_f.positive? }.max_by { |order| order[:amount].to_f }
  end

  def orders_spent = payload[:orders_spent]

  def reports_count = payload[:reports_count]

  def votes_cast = payload[:votes_cast]

  def verdict = payload[:verdict]

  def achievements = payload[:achievements]

  def missions = payload[:missions]

  def leaderboard = payload[:leaderboard]

  private

  # One small, all-primitive payload per viewer. Project collections are still
  # read fresh from the database so a new project shows up straight away.
  def payload
    @payload ||= Rails.cache.fetch([ CACHE_KEY, user.id ], expires_in: CACHE_TTL, race_condition_ttl: CACHE_RACE_TTL) do
      build_payload
    end
  end

  def build_payload
    ledger = load_ledger_totals
    totals = Hash.new(0)
    ledger.each do |type, amounts|
      next if LedgerEntry::REFUND_LEDGERABLE_TYPES.include?(type)

      totals[LedgerEntry.category_key_for(type)] += amounts[:earned]
    end
    categories = totals.map { |key, amount| { key: key, label: CATEGORY_LABELS.fetch(key), amount: amount } }
                       .sort_by { |category| -category[:amount] }
    activity_records = load_activity_records
    sticky_runs = load_sticky_runs

    {
      total_earned: totals.values.sum,
      total_spent: ledger.values.sum { |amounts| amounts[:spent] },
      balance: ledger.values.sum { |amounts| amounts[:earned] - amounts[:spent] },
      categories: categories,
      biggest_haul: load_biggest_haul,
      orders_spent: ledger.fetch(ORDER_TYPE, {})[:spent],
      reports_count: user.reports.count,
      votes_cast: user.votes.count,
      verdict: user.vote_verdict&.verdict.presence || "neutral",
      achievements: load_achievements,
      missions: Mission.where(id: user.completed_mission_ids, deleted_at: nil).order(:name).pluck(:name),
      leaderboard: load_leaderboard,
      streak: load_streak(activity_records, sticky_runs),
      activity_records: activity_records,
      sticky_runs: sticky_runs,
      orders: load_orders,
      devlog_stats: load_devlog_stats,
      ship_payouts: load_ship_payout_stats,
      virality: load_virality_stats
    }
  end

  def activity_records = payload[:activity_records]

  def sticky_runs = payload[:sticky_runs]

  def sticky_run?(date)
    sticky_runs.any? { |run| (run[:started_on]..run[:last_date]).cover?(date) }
  end

  def completed_dates
    @completed_dates ||= activity_records.select { |record| record[:completed] }.map { |record| record[:date] }.to_set
  end

  def load_activity_records
    user.streak_activities
        .order(:activity_date)
        .pluck(:activity_date, :coded_seconds, :manual_credit_at)
        .map do |date, seconds, manual_credit_at|
      {
        date: date,
        seconds: seconds.to_i,
        completed: seconds.to_i >= StreakActivity::DAILY_GOAL_SECONDS || manual_credit_at.present?
      }
    end
  end

  def load_sticky_runs
    user.sticky_streaks.includes(:claims).map do |run|
      { started_on: run.started_on, last_date: run.date_for(StickyStreak::LENGTH), claims: run.claims.size }
    end
  end

  def load_streak(records, runs)
    completed = records.select { |record| record[:completed] }.map { |record| record[:date] }

    {
      current: user.current_streak.to_i,
      longest: user.longest_streak.to_i,
      sticky_runs: runs.size,
      sticky_days: completed.count { |date| runs.any? { |run| (run[:started_on]..run[:last_date]).cover?(date) } },
      claimed_stickers: runs.sum { |run| run[:claims] }
    }
  end

  def activity_level(record)
    return 0 unless record
    return 4 if record[:seconds] >= 2.hours
    return 3 if record[:seconds] >= 1.hour
    return 2 if record[:completed]
    return 1 if record[:seconds].positive?

    0
  end

  # Project already has a default scope that excludes soft-deleted rows, and
  # only these six columns are used by the recap.
  def project_records
    @project_records ||= user.projects.pluck(*PROJECT_FIELDS).map { |values| PROJECT_FIELDS.zip(values).to_h }
  end

  # Earnings, total spend and shop spend all come from two grouped sums.
  def load_ledger_totals
    earned = user.ledger_entries.where("amount > 0").group(:ledgerable_type).sum(:amount)
    spent = user.ledger_entries.where("amount < 0").group(:ledgerable_type)
                .sum(:amount).transform_values { |amount| -amount }

    (earned.keys | spent.keys).to_h do |type|
      [ type, { earned: earned.fetch(type, 0).to_i, spent: spent.fetch(type, 0).to_i } ]
    end
  end

  def load_biggest_haul
    entry = user.ledger_entries.earnings.order(amount: :desc).first
    return nil unless entry

    {
      amount: entry.amount,
      source: CATEGORY_LABELS.fetch(LedgerEntry.category_key_for(entry.ledgerable_type)),
      reason: entry.reason,
      date: entry.created_at
    }
  end

  def load_achievements
    earned = user.achievements.order(earned_at: :desc).to_a
    matches = earned.index_with { |record| Mission::AchievementProxy::SLUG_RE.match(record.achievement_slug.to_s) }
    mission_slugs = matches.values.filter_map { |match| match&.[](:mission_slug) }.uniq
    missions_by_slug = if mission_slugs.any?
      Mission.with_deleted.where(slug: mission_slugs).index_by(&:slug)
    else
      {}
    end

    earned.filter_map do |record|
      achievement = resolve_achievement(record, matches[record], missions_by_slug)
      { name: achievement.name, date: record.earned_at } if achievement
    end
  end

  def resolve_achievement(record, match, missions_by_slug)
    slug = record.achievement_slug.to_s
    return ::Achievement.find(slug) if ::Achievement.slugged.key?(slug.to_sym)
    return unless match

    Mission::AchievementProxy.new(missions_by_slug[match[:mission_slug]], slug: slug)
  end

  # The podium and the total are the same for everyone: cache them separately
  # so a cache miss only has to look up this viewer's rank.
  def load_leaderboard
    scope = User.on_leaderboard
    global = Rails.cache.fetch(LEADERBOARD_CACHE_KEY, expires_in: LEADERBOARD_CACHE_TTL, race_condition_ttl: CACHE_RACE_TTL) do
      {
        total: scope.count,
        top_users: scope.top_by_total_earned(3).pluck(:id, :display_name, :approx_total_earned).map do |id, name, earned|
          { id: id, name: name, earned: earned.to_i }
        end
      }
    end
    global.merge(rank: scope.exists?(user.id) ? scope.total_earned_rank_for(user) : nil)
  end

  def load_orders
    user.shop_orders
        .worth_counting
        .includes(:shop_item)
        .order(created_at: :desc)
        .map do |order|
      {
        name: order.shop_item&.name || "Shop item",
        quantity: order.quantity,
        status: order.aasm_state.to_s.humanize,
        amount: order.total_cost_with_modifiers,
        date: order.created_at
      }
    end
  end

  def load_devlog_stats
    posts = Post.of_devlogs(join: true)
                .where(user_id: user.id, post_devlogs: { deleted_at: nil })
                .where(project_id: project_records.map { |project| project[:id] })
    counts = posts.group("posts.project_id").count
    seconds = posts.group("posts.project_id").sum("post_devlogs.duration_seconds")

    counts.keys.to_h do |project_id|
      [ project_id, { count: counts[project_id].to_i, hours: seconds.fetch(project_id, 0).to_f / 1.hour } ]
    end
  end

  # One query returns each project's ship payouts and the best rate the builder
  # earned on it. The multiplier is already baked into the payout — it is only
  # surfaced here so the recap can call it out.
  def load_ship_payout_stats
    payouts = {}
    rows = Post::ShipEvent
           .joins(:post, :ledger_entries)
           .where(ledger_entries: { user_id: user.id })
           .pluck("posts.project_id", "ledger_entries.amount", "post_ship_events.multiplier")

    rows.each do |project_id, amount, multiplier|
      payout = payouts[project_id] ||= { stardust: 0, multiplier: nil }
      payout[:stardust] += amount.to_i
      payout[:multiplier] = [ payout[:multiplier].to_f, multiplier.to_f ].max if multiplier
    end

    payouts
  end

  def load_virality_stats
    user.ledger_entries
        .where(ledgerable_type: "Project")
        .where("amount > 0")
        .group(:ledgerable_id)
        .sum(:amount)
        .transform_values(&:to_i)
  end
end
