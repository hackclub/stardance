# == Schema Information
#
# Table name: shop_orders
#
#  id                                 :bigint           not null, primary key
#  aasm_state                         :string
#  awaiting_periodical_fulfillment_at :datetime
#  country                            :string(2)
#  external_ref                       :string
#  frozen_address_ciphertext          :text
#  frozen_item_price                  :decimal(6, 2)
#  frozen_modifiers_price             :integer          default(0), not null
#  fulfilled_at                       :datetime
#  fulfilled_by                       :string
#  fulfillment_cost                   :decimal(6, 2)
#  internal_notes                     :text
#  internal_rejection_reason          :text
#  joe_case_url                       :string
#  on_hold_at                         :datetime
#  quantity                           :integer
#  region                             :string(2)
#  rejected_at                        :datetime
#  rejection_reason                   :string
#  tracking_number                    :string
#  created_at                         :datetime         not null
#  updated_at                         :datetime         not null
#  assigned_to_user_id                :bigint
#  fraud_payout_line_id               :bigint
#  fraud_related_project_id           :bigint
#  fraud_review_payout_id             :bigint
#  fulfillment_payout_line_id         :bigint
#  parent_order_id                    :bigint
#  shop_card_grant_id                 :bigint
#  shop_item_id                       :bigint           not null
#  user_id                            :bigint           not null
#  warehouse_package_id               :bigint
#
# Indexes
#
#  idx_shop_orders_aasm_state_created_at_desc       (aasm_state,created_at DESC)
#  idx_shop_orders_item_state_qty                   (shop_item_id,aasm_state,quantity)
#  idx_shop_orders_stock_calc                       (shop_item_id,aasm_state)
#  idx_shop_orders_user_item_state                  (user_id,shop_item_id,aasm_state)
#  idx_shop_orders_user_item_unique                 (user_id,shop_item_id)
#  index_shop_orders_on_assigned_to_user_id         (assigned_to_user_id)
#  index_shop_orders_on_country                     (country)
#  index_shop_orders_on_fraud_review_payout_id      (fraud_review_payout_id)
#  index_shop_orders_on_fulfillment_payout_line_id  (fulfillment_payout_line_id)
#  index_shop_orders_on_parent_order_id             (parent_order_id)
#  index_shop_orders_on_region                      (region)
#  index_shop_orders_on_shop_card_grant_id          (shop_card_grant_id)
#  index_shop_orders_on_shop_item_id                (shop_item_id)
#  index_shop_orders_on_user_id                     (user_id)
#  index_shop_orders_on_warehouse_package_id        (warehouse_package_id)
#
# Foreign Keys
#
#  fk_rails_...  (assigned_to_user_id => users.id) ON DELETE => nullify
#  fk_rails_...  (fraud_review_payout_id => fraud_review_payouts.id)
#  fk_rails_...  (fulfillment_payout_line_id => fulfillment_payout_lines.id)
#  fk_rails_...  (parent_order_id => shop_orders.id)
#  fk_rails_...  (shop_item_id => shop_items.id)
#  fk_rails_...  (user_id => users.id)
#  fk_rails_...  (warehouse_package_id => shop_warehouse_packages.id)
#
class ShopOrder < ApplicationRecord
  has_paper_trail ignore: [ :frozen_address_ciphertext ]

  include AASM
  include Ledgerable
  include FunnelResyncTrigger
  include Shop::AutoApprovable

  belongs_to :user
  belongs_to :shop_item
  belongs_to :shop_card_grant, optional: true
  belongs_to :parent_order, class_name: "ShopOrder", optional: true
  has_many :accessory_orders, class_name: "ShopOrder", foreign_key: :parent_order_id, dependent: :destroy
  has_many :shop_order_modifier_selections, dependent: :destroy
  has_many :selected_modifiers, through: :shop_order_modifier_selections, source: :shop_item_modifier
  has_many :reviews, class_name: "ShopOrderReview", dependent: :destroy
  has_one :mission_submission, class_name: "Mission::Submission", inverse_of: :shop_order
  belongs_to :warehouse_package, class_name: "ShopWarehousePackage", optional: true
  belongs_to :assigned_to_user, class_name: "User", optional: true
  belongs_to :fraud_review_payout, optional: true, inverse_of: :shop_orders
  belongs_to :fulfillment_payout_line, optional: true
  # Banned users' projects are usually soft-deleted by the time their orders are
  # rejected, so a deleted project is still a valid thing to point at.
  belongs_to :fraud_related_project, -> { with_deleted }, class_name: "Project", optional: true, foreign_key: :fraud_related_project_id, inverse_of: false

  # has_many :payouts, as: :payable, dependent: :destroy

  # Encrypt frozen_address using Lockbox
  has_encrypted :frozen_address, type: :json

  validates :quantity, presence: true, numericality: { only_integer: true, greater_than: 0 }, on: :create
  validates :frozen_address, presence: true, on: :create
  validate :check_item_enabled, on: :create
  validate :check_one_per_person_ever_limit, on: :create
  validate :check_max_quantity_limit, on: :create
  validate :check_user_balance, on: :create
  validate :check_regional_availability, on: :create
  validate :check_free_stickers_requirement, on: :create
  validate :check_devlog_for_free_stickers, on: :create
  validate :check_single_shop_intro_item, on: :create
  validate :check_stock, on: :create
  validate :check_ship_requirement, on: :create
  validate :check_achievement_requirement, on: :create
  validate :check_mission_unlock_requirement, on: :create
  validate :check_mission_prize_requires_redemption, on: :create

  # A free redemption is gated by an approval: a Mission::Submission
  # (after-ship prize), a Certification::FundingRequest (after-design kit), a
  # StickyStreak (a completed challenge day), or a Finality::RaffleSelection
  # (an admin-awarded raffle prize). Any one makes the order free.
  #
  # A redemption also waives the "you have not earned the right to buy this"
  # checks (achievement, ship count, mission unlock), because the prize itself
  # is how the item was earned and the surface offering it has already said
  # yes. Item availability, stock and regional limits still apply. Only Finality
  # visitor tickets waive the prior-purchase limit. Normal checkout retains its
  # identity verification and tutorial gates; admin-awarded Finality prizes go
  # straight to fulfillment and skip the checkout tutorial requirement.
  attr_accessor :redeeming_mission_submission, :redeeming_funding_request, :redeeming_sticky_streak, :redeeming_finality_selection

  def redeeming_prize?
    redeeming_mission_submission.present? ||
      redeeming_funding_request.present? ||
      redeeming_sticky_streak.present? ||
      redeeming_finality_selection.present?
  end

  # A ban rejects every order the user has open at once, so there is no single
  # project behind it the way there is for a reviewer's rejection.
  attr_accessor :system_rejection

  validates :internal_rejection_reason, presence: true, if: :rejected?
  validates :fraud_related_project_id, presence: true, if: -> { rejected? && !system_rejection }
  validate :fraud_related_project_exists, if: -> { fraud_related_project_id.present? }

  after_create :create_negative_payout
  after_create { shop_item&.forget_sale_units_sold }
  after_create :assign_default_user
  after_create :notify_amber_if_verification_call_required
  after_create :hold_if_usps_suspended
  # All three run before_validation (not before_create) so frozen_item_price
  # and region are populated in time for check_user_balance /
  # check_regional_availability to actually validate against them, instead of
  # running before either is set.
  before_validation :set_region_from_address, on: :create
  before_validation :set_country_from_address, on: :create
  before_validation :freeze_item_price, on: :create
  after_commit :notify_user_of_status_change, if: :saved_change_to_aasm_state?
  after_commit :notify_user_of_tracking_update, if: :tracking_number_newly_set?
  after_commit :schedule_hold_release, if: :placed_on_hold?

  HOLD_DURATION = 7.days

  # The status DMs for these states already show the tracking number, so one
  # saved alongside such a transition doesn't need a DM of its own.
  STATES_SHOWING_TRACKING = %w[awaiting_periodical_fulfillment fulfilled].freeze

  scope :expired_holds, ->(now = Time.current) {
    cutoff = now - HOLD_DURATION
    where(aasm_state: "on_hold")
      .where("on_hold_at <= :cutoff OR (on_hold_at IS NULL AND updated_at <= :cutoff)", cutoff: cutoff)
  }
  scope :worth_counting, -> { where.not(aasm_state: %w[rejected refunded]) }
  scope :real, -> { without_item_type("ShopItem::FreeStickers") }
  # Sticky Streak stickers clear review on their own and ship outside the batch
  # sweep, and one 21-day run adds 21 of them per person, so counting them
  # alongside the orders a human actually works buries that work. They still
  # show up in the queues themselves; they just leave the numbers alone.
  scope :without_streak_stickers, -> { without_item_type("ShopItem::StickyStreakSticker") }
  scope :manually_fulfilled, -> { joins(:shop_item).merge(ShopItem.where(type: ShopItem::MANUAL_FULFILLMENT_TYPES)) }
  scope :with_item_type, ->(item_type) { joins(:shop_item).where(shop_items: { type: item_type.to_s }) }
  scope :without_item_type, ->(item_type) { joins(:shop_item).where.not(shop_items: { type: item_type.to_s }) }

  DIGITAL_FULFILLMENT_TYPES = %w[
    ShopItem::HCBGrant
    ShopItem::HCBPreauthGrant
    ShopItem::ThirdPartyDigital
    ShopItem::WarehouseItem
    ShopItem::FreeStickers
    ShopItem::SillyItemType
  ].freeze

  DIGITAL_ITEM_TYPES = %w[
    ShopItem::HCBGrant
    ShopItem::HCBPreauthGrant
    ShopItem::ThirdPartyDigital
  ]

  def full_name
    "#{user.display_name}'s order for #{quantity} #{shop_item.name.pluralize(quantity)}"
  end

  def cancel_by_user
    return { success: false, error: "Free sticker orders cannot be cancelled" } if shop_item.is_a?(ShopItem::FreeStickers)
    return { success: false, error: "Your order can not be canceled" } unless may_refund?

    with_lock do
      return { success: false, error: "Your order can not be canceled" } unless may_refund?

      refund!
      accessory_orders.each { |accessory_order| accessory_order.refund! if accessory_order.may_refund? }
    end
    { success: true, order: self }
  end

  def can_view_address?(viewer)
    return false unless viewer

    return true if viewer.admin?

    return false if DIGITAL_FULFILLMENT_TYPES.include?(shop_item.type)

    # Fulfillment person can see addresses in their assigned regions
    if viewer.fulfillment_person?
      return true unless viewer.has_regions?
      return viewer.has_region?(region)
    end

    # Fraud dept + fulfillment person can see addresses
    return true if viewer.fraud_dept? && viewer.fulfillment_person?

    # this makes it so sellers for items can see addresses for their items
    return true if shop_item.user_id == viewer.id && shop_item.type == "ShopItem::HackClubberItem"

    false
  end

  def decrypted_address_for(viewer)
    return nil unless can_view_address?(viewer)

    # Log the access
    PaperTrail::Version.create!(
      item_type: "ShopOrder",
      item_id: id,
      event: "address_access",
      whodunnit: viewer.id,
      object_changes: {
        accessed_at: Time.current,
        user_id: viewer.id,
        order_id: id,
        reason: "address_decryption"
      }.to_yaml
    )

    frozen_address
  end

  aasm timestamps: true, requires_lock: true do
    # Normal states
    state :pending, initial: true
    state :awaiting_verification
    state :awaiting_verification_call
    state :awaiting_periodical_fulfillment
    state :fulfilled

    # Exception states
    state :rejected
    state :on_hold
    state :refunded

    event :queue_for_verification do
      transitions from: :pending, to: :awaiting_verification
    end

    event :queue_for_verification_call do
      transitions from: :pending, to: :awaiting_verification_call
    end

    event :queue_for_fulfillment do
      transitions from: %i[pending awaiting_verification_call], to: :awaiting_periodical_fulfillment
      after do
        assign_default_user
      end
    end

    event :mark_rejected do
      transitions from: %i[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment on_hold], to: :rejected
      before do |rejection_reason|
        self.rejection_reason = rejection_reason
      end
      after do
        create_refund_payout
      end
    end

    event :mark_fulfilled do
      transitions to: :fulfilled
      before do |external_ref = nil, fulfillment_cost = nil, fulfilled_by = nil, tracking_number = nil|
        self.external_ref = external_ref
        self.fulfillment_cost = fulfillment_cost if fulfillment_cost
        self.fulfilled_by = fulfilled_by if fulfilled_by
        self.tracking_number = tracking_number.to_s.strip if tracking_number.present?
      end
      after do
        mark_stickers_received if shop_item.is_a?(ShopItem::FreeStickers)
      end
    end

    event :place_on_hold do
      transitions from: %i[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment], to: :on_hold
    end

    event :take_off_hold do
      transitions from: :on_hold, to: :pending
    end

    event :refund do
      transitions from: %i[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment fulfilled], to: :refunded
      after do
        create_refund_payout
      end
    end
  end

  def hold_expires_at
    return unless on_hold?

    (on_hold_at || updated_at) + HOLD_DURATION
  end

  def hold_expired?(now = Time.current)
    expiration = hold_expires_at
    expiration.present? && expiration <= now
  end

  def digital?
    DIGITAL_ITEM_TYPES.include?(shop_item.type)
  end

  def grant?
    shop_item.is_a?(ShopItem::HCBGrant) || shop_item.is_a?(ShopItem::HCBPreauthGrant)
  end

  # Where to follow the parcel: the carrier tracking number, or a Hack Club
  # mail id in external_ref. Any other external_ref is the supplier's order
  # number and is never presented as tracking (see #order_reference).
  def tracking_link
    TrackingLink.for(tracking_number) || (TrackingLink.for(external_ref) if hack_club_mail_ref?)
  end

  def order_reference
    external_ref.presence unless hack_club_mail_ref?
  end

  def hack_club_mail_ref?
    external_ref.to_s.start_with?(*TrackingLink::HACK_CLUB_MAIL_PREFIXES)
  end

  # Sets (or clears, when blank) the carrier tracking and audit logs the
  # change as `tracking_updated` against `by`. The buyer's DM comes from the
  # after_commit hook. Shared by the admin order page and the API.
  def update_tracking(code, by:)
    return false unless update(tracking_number: code.to_s.strip.presence)

    if saved_change_to_tracking_number?
      PaperTrail::Version.create!(
        item_type: "ShopOrder",
        item_id: id,
        event: "tracking_updated",
        whodunnit: by.id,
        object_changes: { tracking_number: saved_change_to_tracking_number }
      )
    end
    true
  end

  def topup_url
    return nil unless grant?

    "https://ui3.hcb.hackclub.com/donations/start/flavortown?email=#{user.email}&message=#{}"
  end

  HIGH_VALUE_THRESHOLD = 2000

  def total_cost
    frozen_item_price * quantity
  end

  def accessory_orders_total_cost
    accessory_orders.sum(Arel.sql("frozen_item_price * quantity"))
  end

  def total_cost_with_accessories
    total_cost + (accessory_orders_total_cost || 0)
  end

  def total_cost_with_modifiers
    total_cost + (frozen_modifiers_price || 0)
  end

  def high_value?
    frozen_item_price > HIGH_VALUE_THRESHOLD ||
      total_cost > HIGH_VALUE_THRESHOLD ||
      total_cost_with_accessories > HIGH_VALUE_THRESHOLD ||
      total_cost_with_modifiers > HIGH_VALUE_THRESHOLD
  end

  def review_count(verdict)
    reviews.count { |review| review.verdict == verdict }
  end

  # Verdicts are counted apart: two approvals do not clear a rejection, and a
  # split decision clears neither, so a third reviewer breaks the tie.
  def requires_additional_review?(verdict = ShopOrderReview::APPROVE)
    high_value? && review_count(verdict) < ShopOrderReview::REQUIRED_COUNT
  end

  # Neither verdict has carried, so the order cannot move until someone else
  # weighs in. The mirror of ShopOrderReview.awaiting_another_reviewer.
  def awaiting_another_review?
    requires_additional_review?(ShopOrderReview::APPROVE) && requires_additional_review?(ShopOrderReview::REJECT)
  end

  # One reviewer's verdict on a high-value order, with the audit entry the
  # order page and the fraud dashboard read back. Returns the review, carrying
  # its errors when it could not be recorded.
  def record_review(user:, verdict:, reason:)
    with_lock do
      previous_count = reviews.count
      review = reviews.build(user: user, verdict: verdict, reason: reason)

      if review.save
        ::PaperTrail::Version.create!(
          item_type: "ShopOrder",
          item_id: id,
          event: "review",
          whodunnit: user.id,
          object_changes: {
            review_count: [ previous_count, previous_count + 1 ],
            verdict: review.verdict,
            reason: review.reason
          }
        )
        reviews.reset
      end

      review
    end
  end

  def fraud_review_state?
    aasm_state.in?(FRAUD_REVIEW_STATES)
  end

  def approvable?
    (pending? || awaiting_verification_call?) && !requires_additional_review?
  end

  # States that still need a fraud/shop-manager verdict, mirroring the
  # Certification::Ship review queue for the fraud dashboard overview.
  REVIEW_QUEUE_STATES = %w[pending awaiting_verification awaiting_verification_call on_hold].freeze

  # The states the fraud queue can actually act on. Narrower than
  # REVIEW_QUEUE_STATES on purpose: an awaiting_verification order is waiting on
  # the buyer, not on a reviewer, so it would sit at the top of an age-sorted
  # queue that nobody can clear.
  FRAUD_REVIEW_STATES = %w[pending on_hold].freeze

  # Every state mark_rejected can leave. Banning a user has to clear all of
  # them, not just the two an order passes through on the way to fulfillment.
  REJECTABLE_STATES = %w[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment on_hold].freeze

  # Health target for the review queue, same shape as Certification::Ship::QUEUE_TARGET.
  QUEUE_TARGET = 25

  # "Waiting too long" threshold for the fraud dashboard overview.
  LONG_WAIT_DAYS = 14

  # An order is "decided" once it leaves the queue for good: approved for
  # fulfillment (queued or, for digital items, fulfilled outright) or
  # rejected. Rejection can happen after approval (e.g. fraud caught late),
  # so rejected_at wins the tie when both are present.
  DECIDED_AT_SQL = "COALESCE(rejected_at, awaiting_periodical_fulfillment_at, fulfilled_at)"

  # Reviewer state transitions that count as a decision when tallying who
  # cleared the queue, read off the ShopOrder audit trail.
  DECISION_TARGET_STATES = %w[rejected awaiting_periodical_fulfillment fulfilled].freeze

  # Snapshot of fraud review queue health, shown on the fraud dashboard.
  def self.dashboard_stats(now: Time.current)
    today = now.beginning_of_day
    week = now.beginning_of_week

    queue = where(aasm_state: REVIEW_QUEUE_STATES)
    decided = where("#{DECIDED_AT_SQL} IS NOT NULL")
    decided_count = decided.count
    rejected_count = where.not(rejected_at: nil).count
    approved_count = decided_count - rejected_count

    {
      pending: queue.count,
      approved: approved_count,
      rejected: rejected_count,
      decided: decided_count,
      approval_rate: decided_count.zero? ? nil : (approved_count * 100.0 / decided_count).round(1),
      decisions_today: decided.where("#{DECIDED_AT_SQL} >= ?", today).count,
      new_today: where(created_at: today..).count,
      decisions_this_week: decided.where("#{DECIDED_AT_SQL} >= ?", week).count,
      new_this_week: where(created_at: week..).count,
      oldest_pending: queue.order(created_at: :asc).first,
      queue_target: QUEUE_TARGET,
      long_wait_days: LONG_WAIT_DAYS,
      overdue_pending: queue.where("created_at < ?", now - LONG_WAIT_DAYS.days).count
    }
  end

  # Reviewers ranked by decisions made over a window, sourced from the audit
  # trail since (unlike Certification::Ship) ShopOrder doesn't carry its own
  # reviewer_id column. Returns rows of { name:, count: } for :daily, :weekly,
  # or :alltime.
  def self.leaderboard(period, now: Time.current, limit: 10)
    scope = PaperTrail::Version
              .where(item_type: "ShopOrder")
              .where.not(whodunnit: nil)
              # Unattended approvals stamp a class name rather than a user id;
              # they belong in the audit log, not in a ranking of reviewers.
              .where("whodunnit ~ '^[0-9]+$'")
              .where("object_changes -> 'aasm_state' ->> 1 IN (?)", DECISION_TARGET_STATES)

    case period.to_sym
    when :daily  then scope = scope.where(created_at: now.beginning_of_day..)
    when :weekly then scope = scope.where(created_at: now.beginning_of_week..)
    end

    counts = scope.group(:whodunnit)
                  .order(Arel.sql("COUNT(*) DESC"))
                  .limit(limit)
                  .count

    users = User.where(id: counts.keys.map(&:to_i)).index_by(&:id)

    counts.map do |whodunnit, count|
      { name: users[whodunnit.to_i]&.display_name || "User ##{whodunnit}", count: count }
    end
  end

  def approve!
    shop_item.fulfill!(self) if shop_item.respond_to?(:fulfill!)
  end

  def mark_stickers_received
    user.update(has_gotten_free_stickers: true)
  end

  def get_agh_contents = shop_item.get_agh_contents(self)

  def notify_user_of_status_change
    # Don't notify the user when an order is placed on hold — they shouldn't know
    return if aasm_state == "on_hold"
    return if silent_status_change?

    Notifications::ShopOrders::StatusChanged.notify(
      recipient: user,
      record: self,
      params: { "state" => aasm_state },
      priority: Notifications::ShopOrders::StatusChanged.priority_for(aasm_state)
    )
  end

  private

  def tracking_number_newly_set?
    return false unless saved_change_to_tracking_number? && tracking_number.present?

    !(saved_change_to_aasm_state? && aasm_state.in?(STATES_SHOWING_TRACKING))
  end

  def notify_user_of_tracking_update
    Notifications::ShopOrders::TrackingUpdated.notify(
      recipient: user,
      record: self,
      params: { "tracking_number" => tracking_number }
    )
  end

  def placed_on_hold?
    saved_change_to_aasm_state? && on_hold?
  end

  def schedule_hold_release
    expiration = hold_expires_at
    Shop::ReleaseExpiredOrderHoldsJob.set(wait_until: expiration).perform_later(expiration)
  end

  def freeze_item_price
    return unless shop_item
    return if frozen_item_price.present?

    # Redeeming an approved prize is free regardless of the item's normal
    # price: freezing 0 skips the balance check, the negative payout, and any
    # refund-on-reject (all gated on frozen_item_price > 0), so a regular shop
    # item given as a prize never touches the ledger.
    if redeeming_prize?
      self.frozen_item_price = 0
      return
    end

    # Use price_for_user so any per-user pricing is enforced at purchase, not
    # just displayed. region is set by set_region_from_address, which runs
    # first, so this is always the region the order actually ships to.
    self.frozen_item_price = shop_item.price_for_user(user, region.presence || "XX")
  end

  def check_item_enabled
    errors.add(:base, "This item is not available for purchase.") unless shop_item.enabled?
  end

  def check_one_per_person_ever_limit
    return unless shop_item&.one_per_person_ever?

    if quantity && quantity > 1
      errors.add(:quantity, "can only be 1 for #{shop_item.name} (once per person item).")
      return
    end

    # Winning a visitor ticket is allowed even if the winner already bought one.
    return if redeeming_finality_selection&.prize_key == "kennedy"

    existing_order = user.shop_orders.joins(:shop_item).where(shop_item: shop_item).worth_counting
    existing_order = existing_order.where.not(id: id) if persisted?

    if existing_order.exists?
      errors.add(:base, "You can only order #{shop_item.name} once per person.")
    end
  end

  def check_max_quantity_limit
    return unless shop_item&.max_qty && quantity

    if quantity > shop_item.max_qty
      errors.add(:quantity, "cannot exceed #{shop_item.max_qty} for this item.")
    end
  end

  def check_user_balance
    return if redeeming_prize?
    return unless frozen_item_price&.positive? && quantity.present?

    # total_cost_with_modifiers, not just the item price: it's what
    # create_negative_payout actually deducts, so the balance check has to
    # match or a modifier-priced order can still push the ledger negative.
    total_cost_for_validation = total_cost_with_modifiers
    if user&.balance&.< total_cost_for_validation
      shortage = total_cost_for_validation - (user.balance || 0)
      errors.add(:base, "Insufficient balance. You need #{shortage} more tickets.")
    end
  end

  def check_mission_unlock_requirement
    return if redeeming_prize?
    return unless shop_item&.mission_locked_for?(user)
    errors.add(:base, "This item is locked behind a mission you haven't completed yet.")
  end

  def check_mission_prize_requires_redemption
    return unless shop_item&.mission_prize_only?
    return if redeeming_prize?
    errors.add(:base, "This item can only be claimed by redeeming a prize you have earned.")
  end

  USPS_SUSPENDED_COUNTRIES = %w[
    AF BY CU ER HT IR SC SD YE
  ].freeze

  USPS_SUSPENSION_EXEMPT_TYPES = %w[
    ShopItem::HCBGrant
    ShopItem::HCBPreauthGrant
    ShopItem::ThirdPartyDigital
    ShopItem::SillyItemType
    ShopItem::SpecialFulfillmentItem
    ShopItem::TutorialNothing
  ].freeze

  def check_regional_availability
    return unless shop_item.present? && frozen_address.present?

    address_country = frozen_address["country"]
    return unless address_country.present?

    if USPS_SUSPENDED_COUNTRIES.include?(address_country.upcase) && !USPS_SUSPENSION_EXEMPT_TYPES.include?(shop_item.type)
      errors.add(:base, "Orders to this country are currently suspended due to USPS service restrictions.")
      return
    end

    if shop_item.blocked_countries&.include?(address_country.upcase)
      errors.add(:base, "This item cannot be shipped to that country due to logistical constraints.")
      return
    end

    address_region = Shop::Regionalizable.country_to_region(address_country)

    # Allow items enabled for the address region OR for XX (Rest of World)
    unless shop_item.enabled_in_region?(address_region) || shop_item.enabled_in_region?("XX")
      errors.add(:base, "This item is not available for shipping to #{address_country}.")
    end
  end

  def check_free_stickers_requirement
    return if redeeming_finality_selection.present? # An admin awards this prize outside checkout.
    return if Rails.env.development?
    return if user&.has_gotten_free_stickers?
    return if shop_item.is_a?(ShopItem::FreeStickers)
    return if shop_item.is_a?(ShopItem::TutorialNothing)
    return if user.shop_orders.joins(:shop_item).where(shop_items: { type: "ShopItem::FreeStickers" }).worth_counting.exists?
    return if user.shop_orders.joins(:shop_item).where(shop_items: { type: "ShopItem::TutorialNothing" }).worth_counting.exists?

    errors.add(:base, "You must complete the shop tutorial first before ordering other items!")
  end

  # The shop intro offers free stickers *or* the free "nothing" item, and a
  # user only ever gets one of them.
  def check_single_shop_intro_item
    return unless shop_item.is_a?(ShopItem::FreeStickers) || shop_item.is_a?(ShopItem::TutorialNothing)

    intro_orders = user.shop_orders.joins(:shop_item)
                       .where(shop_items: { type: %w[ShopItem::FreeStickers ShopItem::TutorialNothing] })
                       .worth_counting
    return unless intro_orders.exists?

    errors.add(:base, "You've already claimed your free shop intro item.")
  end

  def check_devlog_for_free_stickers
    return if Rails.env.development?
    return unless shop_item.is_a?(ShopItem::FreeStickers)
    return if Post.where(user: user, postable_type: "Post::Devlog").exists?

    errors.add(:base, "You must post at least one devlog before ordering free stickers!")
  end

  def check_stock
    return unless shop_item&.limited? && shop_item&.stock.present?

    remaining = redeeming_finality_selection.present? ? shop_item.remaining_finality_stock : shop_item.remaining_stock
    return unless remaining.present?

    if remaining <= 0
      errors.add(:base, "#{shop_item.name} is out of stock.")
    elsif quantity.present? && quantity > remaining
      errors.add(:base, "Only #{remaining} #{shop_item.name.pluralize(remaining)} left in stock.")
    end
  end

  def check_ship_requirement
    return if redeeming_prize?
    return unless shop_item&.requires_ship?
    return if shop_item.meet_ship_require?(user)

    s = shop_item.required_ships_start_date.strftime("%B %d, %Y")
    e = shop_item.required_ships_end_date.strftime("%B %d, %Y")
    c = shop_item.required_ships_count

    errors.add(:base, "You must have shipped at least #{c} #{'project'.pluralize(c)} between #{s} and #{e} to purchase this item.")
  end

  def check_achievement_requirement
    return if redeeming_prize?
    return unless shop_item&.requires_achievement?
    return if shop_item.meet_achievement_require?(user)

    n = shop_item.requires_achievement.map { |s| Achievement.find(s).name }
    msg = n.size == 1 ? "the \"#{n.first}\" achievement" : "one of the \"#{n.to_sentence(two_words_connector: ' or ', last_word_connector: ', or ')}\" achievements"
    errors.add(:base, "You must earn #{msg} to purchase this item.")
  end

  def create_negative_payout
    return unless frozen_item_price.present? && frozen_item_price > 0 && quantity.present?

    user.ledger_entries.create!(
      amount: -total_cost_with_modifiers,
      reason: "Shop order of #{shop_item.name.pluralize(quantity)}",
      created_by: "System",
      ledgerable: self
    )
  end

  def create_refund_payout
    return unless frozen_item_price.present? && frozen_item_price > 0 && quantity.present?
    return if shop_item.is_a?(ShopItem::FreeStickers)

    user.ledger_entries.create!(
      amount: total_cost_with_modifiers,
      reason: "Refund for rejected order of #{shop_item.name.pluralize(quantity)}",
      created_by: "System",
      ledgerable: self
    )
  end

  def fraud_related_project_exists
    unless Project.with_deleted.exists?(fraud_related_project_id)
      errors.add(:fraud_related_project_id, "project ##{fraud_related_project_id} does not exist")
    end
  end

  def set_region_from_address
    return if region.present?
    return unless frozen_address.present? && frozen_address["country"].present?

    self.region = Shop::Regionalizable.country_to_region(frozen_address["country"])
  end

  def set_country_from_address
    return if country.present?
    return unless frozen_address.present? && frozen_address["country"].present?

    self.country = frozen_address["country"].upcase
  end

  def assign_default_user
    return if assigned_to_user_id.present?

    assignee_id = shop_item&.default_assignee_for_region(region)
    return unless assignee_id.present?

    update(assigned_to_user_id: assignee_id)
  end

  def notify_amber_if_verification_call_required
    return unless shop_item.requires_verification_call?

    SendSlackDmJob.perform_later(
      "U054VC2KM9P",
      nil,
      blocks_path: "notifications/shop_orders/new_verification_call_order",
      locals: { order: self }
    )
  end

  def hold_if_usps_suspended
    return unless frozen_address.present?

    address_country = frozen_address["country"]
    return unless address_country.present?
    return if USPS_SUSPENSION_EXEMPT_TYPES.include?(shop_item.type)
    return unless USPS_SUSPENDED_COUNTRIES.include?(address_country.upcase)

    place_on_hold! if may_place_on_hold?
  end
end
