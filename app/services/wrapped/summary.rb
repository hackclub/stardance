# frozen_string_literal: true

# All-time recap of one user's activity. Everything is read from existing
# records — the ledger is the source of truth for stardust, so ship payouts are
# matched back to their projects through the ship event's post.
class Wrapped::Summary
  ORDER_TYPE = "ShopOrder"
  CACHE_KEY = "wrapped/stats/v3".freeze
  CACHE_TTL = 30.minutes

  CATEGORY_LABELS = LedgerEntry::CATEGORIES.transform_values { |details| details[:label] }
                                           .merge("reviewer" => "Reviewer / GOI bonuses")
                                           .freeze

  attr_reader :user

  def initialize(user)
    @user = user
  end

  def total_earned = stats[:total_earned]

  def total_spent = stats[:total_spent]

  def balance = stats[:balance]

  def categories = stats[:categories]

  def biggest_haul = stats[:biggest_haul]

  def streak = stats[:streak]

  def activity_graph
    @activity_graph ||= begin
      completed = completed_dates
      dates = StreakActivity::CALENDAR_FIRST_MONTH.beginning_of_week(:sunday)..StreakActivity::CALENDAR_LAST_MONTH.end_of_month.end_of_week(:sunday)
      records_by_date = activity_records.index_by { |record| record[:date] }

      {
        active_days: activity_records.count { |record| record[:seconds].positive? || record[:completed] },
        total_seconds: activity_records.sum { |record| record[:seconds] },
        days: dates.map do |date|
          record = records_by_date[date]
          {
            date: date,
            seconds: record&.dig(:seconds) || 0,
            level: activity_level(record),
            sticky: sticky_runs.any? { |run| run.covers?(date) },
            completed: completed.include?(date)
          }
        end
      }
    end
  end

  def devlog_projects
    @devlog_projects ||= begin
      projects = project_records.to_h { |project| [ project.id, project.title ] }
      rows = Post.of_devlogs(join: true)
                 .where(user_id: user.id, post_devlogs: { deleted_at: nil })
                 .where(project_id: projects.keys)
                 .group("posts.project_id")
                 .pluck("posts.project_id", Arel.sql("COUNT(*)"),
                        Arel.sql("COALESCE(SUM(post_devlogs.duration_seconds), 0)"))

      rows.filter_map do |project_id, count, duration_seconds|
        title = projects[project_id]
        next unless title

        {
          id: project_id,
          title: title,
          count: count.to_i,
          hours: duration_seconds.to_f / 1.hour
        }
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
      payouts = ship_payout_stats
      virality = virality_stats
      projects = project_records.select do |project|
        project.shipped_at.present? || (project.ship_status.present? && project.ship_status != "draft")
      end

      projects.map do |project|
        stats = payouts.fetch(project.id, {})
        virality_amount = virality.fetch(project.id, 0)
        ship_stardust = stats[:stardust] || 0
        hours = project.duration_seconds.to_f / 1.hour
        total_stardust = ship_stardust + virality_amount
        {
          id: project.id,
          title: project.title,
          hours: hours,
          stardust: ship_stardust,
          virality: virality_amount,
          total_stardust: total_stardust,
          stardust_per_hour: hours.positive? ? total_stardust.to_f / hours : nil,
          multiplier: stats[:multiplier]
        }
      end.sort_by { |project| [ -project[:total_stardust], -project[:stardust] ] }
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
                    .select { |project| project.marked_fire_at.present? }
                    .sort_by(&:marked_fire_at)
                    .map { |project| { id: project.id, title: project.title, date: project.marked_fire_at } }
  end

  def virality_projects
    @virality_projects ||= begin
      virality = virality_stats
      return [] if virality.empty?

      projects = project_records.index_by(&:id)
      virality.map do |project_id, amount|
        project = projects[project_id]
        next unless project

        {
          id: project.id,
          title: project.title,
          virality: amount
        }
      end.compact.sort_by { |project| -project[:virality] }
    end
  end

  def orders
    @orders ||= user.shop_orders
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

  def orders_count = orders.size

  def biggest_purchase
    @biggest_purchase ||= orders.select { |order| order[:amount].to_f.positive? }.max_by { |order| order[:amount].to_f }
  end

  def orders_spent = stats[:orders_spent]

  def reports_count = stats[:reports_count]

  def votes_cast = stats[:votes_cast]

  def verdict = stats[:verdict]

  def achievements = stats[:achievements]

  def missions = stats[:missions]

  def leaderboard = stats[:leaderboard]

  private

  def activity_records
    @activity_records ||= user.streak_activities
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

  def completed_dates
    @completed_dates ||= activity_records.select { |record| record[:completed] }.map { |record| record[:date] }.to_set
  end

  def sticky_runs
    @sticky_runs ||= user.sticky_streaks.includes(:claims).order(:started_on).to_a
  end

  def load_streak
    {
      current: user.current_streak.to_i,
      longest: user.longest_streak.to_i,
      sticky_runs: sticky_runs.size,
      sticky_days: completed_dates.count { |date| sticky_runs.any? { |run| run.covers?(date) } },
      claimed_stickers: sticky_runs.sum { |run| run.claims.size }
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

  def project_records
    @project_records ||= user.projects.where(deleted_at: nil).order(:title).to_a
  end

  # Cache compact aggregates, following the existing HourFunnel/ShipFunnel
  # pattern. Project and order tables stay uncached because their all-time rows
  # can be large and should not accumulate in Redis for every viewer.
  def stats
    @stats ||= Rails.cache.fetch([ CACHE_KEY, user.id ], expires_in: CACHE_TTL) { build_stats }
  end

  def build_stats
    categories = load_categories

    {
      total_earned: categories.sum { |category| category[:amount] },
      total_spent: -user.ledger_entries.where("amount < 0").sum(:amount),
      balance: user.balance,
      categories: categories,
      biggest_haul: load_biggest_haul,
      orders_spent: -user.ledger_entries.where(ledgerable_type: ORDER_TYPE).where("amount < 0").sum(:amount),
      reports_count: user.reports.count,
      votes_cast: user.votes.count,
      verdict: user.vote_verdict&.verdict.presence || "neutral",
      achievements: load_achievements,
      missions: Mission.where(id: user.completed_mission_ids, deleted_at: nil).order(:name).pluck(:name),
      leaderboard: load_leaderboard,
      streak: load_streak
    }
  end

  def load_categories
    totals = Hash.new(0)
    user.ledger_entries.earnings.group(:ledgerable_type).sum(:amount).each do |ledgerable_type, amount|
      totals[LedgerEntry.category_key_for(ledgerable_type)] += amount
    end

    totals.map { |key, amount| { key: key, label: CATEGORY_LABELS.fetch(key), amount: amount } }
          .sort_by { |category| -category[:amount] }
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
    mission_slugs = earned.map(&:achievement_slug).grep(Mission::AchievementProxy::SLUG_RE)
    missions_by_slug = if mission_slugs.any?
      mission_names = mission_slugs.filter_map { |slug| Mission::AchievementProxy::SLUG_RE.match(slug)&.[](:mission_slug) }
      Mission.with_deleted.where(slug: mission_names).index_by(&:slug)
    else
      {}
    end

    earned.filter_map do |record|
      achievement = resolve_achievement(record, missions_by_slug)
      { name: achievement.name, date: record.earned_at } if achievement
    end
  end

  def load_leaderboard
    scope = User.on_leaderboard
    ranked = scope.where(id: user.id).exists?
    top_users = scope.top_by_total_earned(3).pluck(:id, :display_name, :approx_total_earned).map do |id, name, earned|
      { id: id, name: name, earned: earned.to_i }
    end

    {
      rank: ranked ? scope.total_earned_rank_for(user) : nil,
      total: scope.count,
      top_users: top_users
    }
  end

  # One query returns each project's ship payouts and the best rate the builder
  # earned on it. The multiplier is already baked into the payout — it is only
  # surfaced here so the recap can call it out.
  def ship_payout_stats
    @ship_payout_stats ||= begin
      stats = Hash.new { |hash, key| hash[key] = { stardust: 0, multiplier: nil } }

      rows = Post::ShipEvent
             .joins(:post, :ledger_entries)
             .where(ledger_entries: { user_id: user.id })
             .pluck("posts.project_id", "ledger_entries.amount", "post_ship_events.multiplier")

      rows.each do |project_id, amount, multiplier|
        stats[project_id][:stardust] += amount.to_i
        stats[project_id][:multiplier] = [ stats[project_id][:multiplier].to_f, multiplier.to_f ].max if multiplier
      end

      stats
    end
  end

  def virality_stats
    @virality_stats ||= user.ledger_entries
                            .where(ledgerable_type: "Project")
                            .where("amount > 0")
                            .group(:ledgerable_id)
                            .sum(:amount)
                            .transform_values(&:to_i)
  end

  def resolve_achievement(record, missions_by_slug)
    slug = record.achievement_slug.to_s
    return ::Achievement.find(slug) if ::Achievement.slugged.key?(slug.to_sym)

    match = Mission::AchievementProxy::SLUG_RE.match(slug)
    return unless match

    Mission::AchievementProxy.new(missions_by_slug[match[:mission_slug]], slug: slug)
  end
end
