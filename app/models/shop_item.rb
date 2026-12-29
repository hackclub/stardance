# == Schema Information
#
# Table name: shop_items
#
#  id                                :bigint           not null, primary key
#  accessory_tag                     :string
#  agh_contents                      :jsonb
#  blocked_countries                 :string           default([]), is an Array
#  buyable_by_self                   :boolean          default(TRUE)
#  default_assigned_user_id_au       :bigint
#  default_assigned_user_id_ca       :bigint
#  default_assigned_user_id_eu       :bigint
#  default_assigned_user_id_in       :bigint
#  default_assigned_user_id_uk       :bigint
#  default_assigned_user_id_us       :bigint
#  default_assigned_user_id_xx       :bigint
#  description                       :string
#  draft                             :boolean          default(FALSE), not null
#  enabled                           :boolean
#  enabled_au                        :boolean
#  enabled_ca                        :boolean
#  enabled_eu                        :boolean
#  enabled_in                        :boolean
#  enabled_uk                        :boolean
#  enabled_until                     :datetime
#  enabled_us                        :boolean
#  enabled_xx                        :boolean
#  hacker_score                      :integer
#  hcb_category_lock                 :string
#  hcb_keyword_lock                  :string
#  hcb_merchant_lock                 :string
#  hcb_one_time_use                  :boolean          default(FALSE)
#  hcb_org_slug                      :string
#  hcb_preauthorization_instructions :text
#  internal_description              :string
#  limited                           :boolean
#  long_description                  :text
#  max_qty                           :integer
#  mission_prize_only                :boolean          default(FALSE), not null
#  name                              :string
#  one_per_person_ever               :boolean
#  past_purchases                    :integer          default(0)
#  payout_percentage                 :integer          default(0)
#  required_ships_count              :integer          default(1)
#  required_ships_end_date           :date
#  required_ships_start_date         :date
#  requires_achievement              :string           default([]), is an Array
#  requires_ship                     :boolean          default(FALSE)
#  requires_verification_call        :boolean          default(FALSE), not null
#  sale_ends_at                      :datetime
#  sale_min_percentage               :integer          default(0), not null
#  sale_name                         :string
#  sale_percentage                   :integer
#  sale_starts_at                    :datetime
#  sale_step_percentage              :integer          default(0), not null
#  show_image_in_shop                :boolean          default(FALSE)
#  show_in_carousel                  :boolean
#  site_action                       :integer
#  source_region                     :string
#  special                           :boolean
#  stock                             :integer
#  ticket_cost                       :integer
#  type                              :string
#  unlisted                          :boolean          default(FALSE)
#  unlock_on                         :date
#  usd_cost                          :decimal(, )
#  usd_offset_au                     :decimal(10, 2)
#  usd_offset_ca                     :decimal(10, 2)
#  usd_offset_eu                     :decimal(10, 2)
#  usd_offset_in                     :decimal(10, 2)
#  usd_offset_uk                     :decimal(10, 2)
#  usd_offset_us                     :decimal(10, 2)
#  usd_offset_xx                     :decimal(10, 2)
#  created_at                        :datetime         not null
#  updated_at                        :datetime         not null
#  created_by_user_id                :bigint
#  default_assigned_user_id          :bigint
#  user_id                           :bigint
#
# Indexes
#
#  index_shop_items_on_created_by_user_id        (created_by_user_id)
#  index_shop_items_on_default_assigned_user_id  (default_assigned_user_id)
#  index_shop_items_on_mission_prize_only        (mission_prize_only)
#  index_shop_items_on_user_id                   (user_id)
#
# Foreign Keys
#
#  fk_rails_...  (created_by_user_id => users.id) ON DELETE => nullify
#  fk_rails_...  (default_assigned_user_id => users.id) ON DELETE => nullify
#  fk_rails_...  (user_id => users.id)
#
class ShopItem < ApplicationRecord
  def self.policy_class = ShopItemPolicy

  has_paper_trail

  include Shop::Regionalizable

  has_ferret_search :name, :description, type: -> { type.demodulize.underscore.humanize }

  before_validation :fix_blacklist
  before_validation :floor_ticket_cost
  before_validation :clean_requires_achievement

  after_commit :invalidate_shop_page_cache

  GITHUB_STICKERS = %w[
    Sti/Git/Inv/Dar
  ].freeze

  NASA_STICKERS = %w[
    Sti/SD/Art/Sheet
    Sti/SD/Art/diecut
  ].freeze

  HC_STICKERS = %w[
    Sti/Bra/BMO/Ovr
    Sti/Bra/CD-/Gra
    Sti/Bra/Can/Let
    Sti/Bra/Cap/Hck
    Sti/Bra/Cas/Mix
    Sti/Bra/Clo/1st
    Sti/Bra/Con/Rod
    Sti/Bra/Ene/Drk
    Sti/Bra/Fla/Emb
    Sti/Bra/Gan/Gan
    Sti/Bra/HC-/CD-
    Sti/Bra/Hei/Chi
    Sti/Bra/Hei/Cof
    Sti/Bra/Hei/Gmr
    Sti/Bra/Hei/Lea
    Sti/Bra/Hei/Pls
    Sti/Bra/Hei/Spe
    Sti/Bra/Hei/Trs
    Sti/Bra/Hel/Nam
    Sti/Bra/Ins/1st
    Sti/Bra/Lic/Plt
    Sti/Bra/O&H/Hug
    Sti/Bra/O&H/Lap
    Sti/Bra/Orp/Cos
    Sti/Bra/Orp/Des
    Sti/Bra/Orp/Plu
    Sti/Bra/Pol/O&H
    Sti/Bra/Pol/Se2
    Sti/Bra/Ram/1st
    Sti/Bra/Ray/1st
    Sti/Bra/Sur/Sum
    Sti/Bra/Tam/1st
    Sti/Bra/The/1st
    Sti/Bra/Und/Sta
    Sti/Bra/Yak/Bot
    Sti/Sti/Fla/Top
    Sti/Sti/Hac/1st
    Sti/Sti/Kaw/1st
    Sti/Sti/Orp/Thu
  ].freeze

  RECENTLY_ADDED_WINDOW = 2.weeks
  SHOP_PAGE_CACHE_KEY = "shop_items/shop_page/v2"
  SHOP_PAGE_CACHE_VERSION_KEY = "shop_items/shop_page/version"
  SHOP_PAGE_CACHE_INITIAL_VERSION = 1

  def self.cached_shop_page_data
    shop_page_data = Rails.cache.fetch(versioned_shop_page_cache_key, expires_in: 5.minutes) do
      buyable = enabled.listed.buyable_standalone.where(mission_prize_only: false).includes(image_attachment: :blob).to_a
      item_ids = buyable.map(&:id)

      reserved_counts = ShopOrder
        .where(shop_item_id: item_ids, aasm_state: %w[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment on_hold fulfilled])
        .group(:shop_item_id).sum(:quantity)

      purchase_counts = ShopOrder
        .where(shop_item_id: item_ids, aasm_state: %w[awaiting_fulfillment fulfilled])
        .group(:shop_item_id).sum(:quantity)

      buyable.each do |item|
        item.instance_variable_set(:@preloaded_reserved_quantity, reserved_counts[item.id] || 0)
        item.instance_variable_set(:@preloaded_purchase_count, purchase_counts[item.id] || 0)
      end

      cutoff = RECENTLY_ADDED_WINDOW.ago
      recently_added = buyable.select { |item| item.created_at >= cutoff && item.type != "ShopItem::FreeStickers" }.sort_by(&:created_at).reverse

      { buyable_standalone: buyable, recently_added: recently_added, reserved_counts:, purchase_counts: }
    end

    shop_page_data[:buyable_standalone].each do |item|
      item.instance_variable_set(:@preloaded_reserved_quantity, shop_page_data[:reserved_counts][item.id] || 0)
      item.instance_variable_set(:@preloaded_purchase_count, shop_page_data[:purchase_counts][item.id] || 0)
    end
    # Sale prices move with every purchase, so their counts stay out of the cache.
    preload_sale_units_sold(shop_page_data[:buyable_standalone])

    shop_page_data
  end

  def self.invalidate_shop_page_cache!
    Rails.cache.write(SHOP_PAGE_CACHE_VERSION_KEY, SHOP_PAGE_CACHE_INITIAL_VERSION, raw: true, unless_exist: true)
    Rails.cache.increment(SHOP_PAGE_CACHE_VERSION_KEY)
  end

  def self.versioned_shop_page_cache_key
    version = Rails.cache.fetch(SHOP_PAGE_CACHE_VERSION_KEY, raw: true) { SHOP_PAGE_CACHE_INITIAL_VERSION }
    "#{SHOP_PAGE_CACHE_KEY}/v=#{version}"
  end

  # Top affordable items for a user, for payout-email recommendations. Reuses the
  # cached shop-page set (already enabled/listed/buyable, non-prize, with stock +
  # purchase counts preloaded) so it adds no extra catalog queries. Only items
  # available in the user's region and within their balance at the real
  # region/user price are eligible (price_for_user is computed once per item and
  # stashed for display, so the email shows exactly what it filtered on). Items
  # the user has wishlisted come first (highest intent), then the most popular
  # affordable items fill the rest. Fails closed to [] so a payout email never
  # breaks on a recommendation error.
  def self.affordable_for(user, limit: 3)
    region  = recommended_region_for(user)
    balance = user.balance

    priced = cached_shop_page_data[:buyable_standalone]
      .reject(&:is_free?)
      .reject(&:out_of_stock?)
      .select { |item| item.enabled_in_region?(region) }
      .map    { |item| [ item, item.price_for_user(user, region) ] }
      .select { |(_item, price)| price <= balance }

    wishlisted_ids = user.wishlisted_shop_items.pluck(:id).to_set
    ordered = priced
      .partition { |(item, _price)| wishlisted_ids.include?(item.id) }
      .flat_map  { |group| group.sort_by { |(item, _price)| -item.current_event_purchases } }
      .first(limit)

    ordered.map do |(item, price)|
      item.instance_variable_set(:@recommended_price, price)
      item
    end
  rescue => e
    Rails.logger.warn("ShopItem.affordable_for failed for user #{user&.id}: #{e.message}")
    []
  end

  # Region for payout-email recommendations. Mirrors the shop's user-data region
  # resolution (shop_region -> saved regions -> primary/first address country) so
  # emailed items + prices match what the recipient sees in the shop. The shop's
  # request-only fallbacks (GeoIP cookie, timezone) aren't available in a mailer,
  # so we end on "US" like the shop's final default.
  def self.recommended_region_for(user)
    return user.shop_region if user.shop_region.present?
    return user.regions.first if user.has_regions?

    addresses = Array(user.addresses)
    address   = addresses.find { |a| a["primary"] } || addresses.first
    country   = address && address["country"]
    region    = Shop::Regionalizable.country_to_region(country) if country.present?
    region.presence || "US"
  end

  # The region/user price affordable_for filtered + should display (falls back to
  # ticket_cost outside the recommendation flow).
  def recommended_price
    instance_variable_defined?(:@recommended_price) ? @recommended_price : ticket_cost
  end

  # User allowed to create/enable shop items without the "check with Amber
  # first" guard in the admin item form.
  AMBER_USER_ID = 355

  MANUAL_FULFILLMENT_TYPES = [
    "ShopItem::HCBGrant",
    "ShopItem::HCBPreauthGrant",
    "ShopItem::ThirdPartyPhysical",
    "ShopItem::SpecialFulfillmentItem"
  ].freeze

  # Item STI types an admin can create/filter by. Centralised here so the item
  # form and the orders filter share one list instead of maintaining their own.
  SELECTABLE_TYPES = [
    "ShopItem::Accessory",
    "ShopItem::HCBGrant",
    "ShopItem::HCBPreauthGrant",
    "ShopItem::HQMailItem",
    "ShopItem::LetterMail",
    "ShopItem::NonmachinableLetterMail",
    "ShopItem::ThirdPartyPhysical",
    "ShopItem::ThirdPartyDigital",
    "ShopItem::WarehouseItem",
    "ShopItem::SpecialFulfillmentItem",
    "ShopItem::HackClubberItem",
    "ShopItem::FreeStickers",
    "ShopItem::StickyStreakSticker",
    "ShopItem::SillyItemType",
    "ShopItem::OutpostTicket"
  ].freeze

  scope :shown_in_carousel, -> { where(show_in_carousel: true) }
  scope :manually_fulfilled, -> { where(type: MANUAL_FULFILLMENT_TYPES) }
  scope :enabled, -> { where(enabled: true, draft: [ nil, false ]).where("shop_items.enabled_until IS NULL OR shop_items.enabled_until > ?", Time.current) }
  scope :listed, -> { where(unlisted: [ nil, false ]) }
  scope :buyable_standalone, -> { where.not(type: "ShopItem::Accessory").or(where(buyable_by_self: true)) }
  scope :recently_added, -> { where(created_at: RECENTLY_ADDED_WINDOW.ago..).order(created_at: :desc) }
  scope :drafts, -> { where(draft: true) }
  scope :published, -> { where(draft: [ nil, false ]) }

  belongs_to :seller, class_name: "User", foreign_key: :user_id, optional: true
  belongs_to :created_by, class_name: "User", foreign_key: :created_by_user_id, optional: true
  belongs_to :default_assigned_user, class_name: "User", optional: true
  belongs_to :default_assigned_user_us, class_name: "User", optional: true
  belongs_to :default_assigned_user_eu, class_name: "User", optional: true
  belongs_to :default_assigned_user_uk, class_name: "User", optional: true
  belongs_to :default_assigned_user_ca, class_name: "User", optional: true
  belongs_to :default_assigned_user_au, class_name: "User", optional: true
  belongs_to :default_assigned_user_in, class_name: "User", optional: true
  belongs_to :default_assigned_user_xx, class_name: "User", optional: true

  # The region's fulfiller, falling back to the general one. Skips accounts
  # that no longer exist: the regional columns have no foreign key, so a
  # deleted user would otherwise make order creation fail.
  def default_assignee_for_region(region)
    regional_assignee = (send("default_assigned_user_id_#{region.downcase}") rescue nil) if region.present?
    candidates = [ regional_assignee, default_assigned_user_id ].compact
    existing = User.where(id: candidates).pluck(:id)
    candidates.find { |id| existing.include?(id) }
  end

  has_one_attached :image do |attachable|
    attachable.variant :carousel_sm,
                       crop_to_content: true,
                       resize_to_limit: [ 160, nil ],
                       format: :webp,
                       preprocessed: true,
                       saver: { strip: true, quality: 75 }

    attachable.variant :carousel_md,
                       crop_to_content: true,
                       resize_to_limit: [ 240, nil ],
                       format: :webp,
                       preprocessed: true,
                       saver: { strip: true, quality: 75 }

    attachable.variant :carousel_lg,
                       crop_to_content: true,
                       resize_to_limit: [ 360, nil ],
                       format: :webp,
                       preprocessed: true,
                       saver: { strip: true, quality: 75 }
  end
  validates :name, :description, :ticket_cost, :type, presence: true
  validates :ticket_cost, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :image, presence: true, on: :create
  validates :required_ships_count, numericality: { only_integer: true, greater_than: 0 }, if: :requires_ship?
  validates :required_ships_start_date, :required_ships_end_date, presence: true, if: :requires_ship?
  validate :is_range_valid, if: :requires_ship?
  validate :validate_achievement_slugs
  validates :sale_percentage, numericality: { only_integer: true, in: 0..100 }, allow_nil: true
  validates :sale_step_percentage, :sale_min_percentage, numericality: { only_integer: true, in: 0..100 }
  validate :sale_window_valid

  has_many :shop_orders, dependent: :restrict_with_error

  has_many :mission_prizes,        class_name: "Mission::Prize",      dependent: :restrict_with_error
  has_many :prize_missions,        through: :mission_prizes, source: :mission
  has_many :mission_shop_unlocks,  class_name: "Mission::ShopUnlock", dependent: :destroy
  has_many :unlocking_missions,    through: :mission_shop_unlocks, source: :mission

  has_many :shop_item_attachments, foreign_key: :parent_item_id, dependent: :destroy
  has_many :accessories, through: :shop_item_attachments, source: :accessory_item

  has_many :shop_wishlists, dependent: :destroy

  has_many :shop_item_modifiers, dependent: :destroy
  accepts_nested_attributes_for :shop_item_modifiers, allow_destroy: true,
    reject_if: proc { |attrs| attrs["name"].blank? }
  has_many :shop_item_categories, dependent: :destroy
  has_many :shop_categories, through: :shop_item_categories
  has_many :shop_item_sources, dependent: :destroy
  has_many :shop_sources, through: :shop_item_sources

  def agh_contents=(value)
    if value.is_a?(String) && value.present?
      begin
        super(JSON.parse(value))
      rescue JSON::ParserError
        errors.add(:agh_contents, "is not valid JSON")
        super(nil)
      end
    else
      super(value)
    end
  end

  def is_free?
    self.ticket_cost.zero?
  end
  def on_sale?
    current_sale_percentage.positive?
  end

  # Clearance sales. sale_percentage is the starting discount. With a window
  # set it only applies between sale_starts_at and sale_ends_at, and every unit
  # sold inside the window knocks sale_step_percentage points off it, never
  # below sale_min_percentage. With no window it is a flat, always-on discount.
  def sale_active?
    return false unless sale_percentage.to_i.positive?
    return false if clearance_sale? && !self.class.clearance_sales_open?

    now = Time.current
    (sale_starts_at.nil? || sale_starts_at <= now) && (sale_ends_at.nil? || now < sale_ends_at)
  end

  def sale_upcoming?
    sale_percentage.to_i.positive? && sale_starts_at.present? && sale_starts_at > Time.current &&
      self.class.clearance_sales_open?
  end

  # A named or scheduled sale is part of the end-of-Stardance clearance. A bare
  # sale_percentage stays an ordinary always-on discount.
  def clearance_sale?
    sale_name.present? || sale_starts_at.present? || sale_ends_at.present?
  end

  # Clearance sales can be set up ahead of time but only take effect, in prices
  # and promotion, once the clearance_sale flag is fully on for everyone.
  def self.clearance_sales_open?
    Flipper.enabled?(:clearance_sale)
  end

  def sale_decays?
    sale_step_percentage.positive? && sale_starts_at.present?
  end

  def current_sale_percentage
    return 0 unless sale_active?
    return sale_percentage unless sale_decays?

    [ sale_percentage - (sale_step_percentage * sale_units_sold), sale_min_percentage ].max
  end

  # The discount once the next unit sells, or nil when it won't change.
  def next_sale_percentage
    return nil unless sale_active? && sale_decays?

    next_percentage = [ current_sale_percentage - sale_step_percentage, sale_min_percentage ].max
    next_percentage unless next_percentage == current_sale_percentage
  end

  # Counted once per instance (or preloaded). Reloading the item (checkout's
  # row lock does) or placing an order for it forgets the count.
  def sale_units_sold
    return 0 unless sale_decays?
    return @sale_units_sold if instance_variable_defined?(:@sale_units_sold)

    @sale_units_sold = shop_orders.worth_counting.where(created_at: sale_starts_at...sale_ends_at).sum(:quantity)
  end

  def forget_sale_units_sold
    remove_instance_variable(:@sale_units_sold) if instance_variable_defined?(:@sale_units_sold)
  end

  def reload(*)
    forget_sale_units_sold
    super
  end

  # One grouped query for every decaying sale in `items`, so a shop page of
  # sale cards doesn't run a count per card.
  def self.preload_sale_units_sold(items)
    decaying = items.select(&:sale_decays?)
    return if decaying.empty?

    counts = ShopOrder.worth_counting.joins(:shop_item)
      .where(shop_item_id: decaying.map(&:id))
      .where("shop_orders.created_at >= shop_items.sale_starts_at")
      .where("shop_items.sale_ends_at IS NULL OR shop_orders.created_at < shop_items.sale_ends_at")
      .group(:shop_item_id).sum(:quantity)

    decaying.each { |item| item.instance_variable_set(:@sale_units_sold, counts[item.id] || 0) }
  end

  # Per-user effective price. Subclasses may override to vary price by user;
  # the default just uses the regional price. This is the price enforced at
  # purchase (see ShopOrder#freeze_item_price).
  def price_for_user(_user, region)
    price_for_region(region)
  end

  # What this item costs Hack Club to fulfill into a region, in USD: the base
  # cost plus that region's offset, falling back to the catch-all offset. A
  # blank region means no offset rather than the catch-all, since we do not
  # know yet where it is going.
  def usd_cost_for_region(region)
    (usd_cost || 0) + usd_offset_for_region(region)
  end

  def usd_offset_for_region(region)
    return 0 if region.blank?

    send("usd_offset_#{region.downcase}") || usd_offset_xx || 0
  end

  def fixed_estimate(price)
    return 0 unless price.present? && price > 0
    price / (Rails.configuration.game_constants.tickets_per_dollar * Rails.configuration.game_constants.dollars_per_mean_hour)
  end

  def hours_estimate_label(price)
    return nil unless price.present? && price.to_f.positive?

    base_hours = fixed_estimate(price).to_f
    return nil unless base_hours.positive?

    high = base_hours.ceil
    low = (base_hours * 0.5).ceil

    low == high ? "~#{low}" : "~#{low}-#{high}"
  end

  def remaining_stock
    return nil unless limited? && stock.present?

    reserved_quantity = if instance_variable_defined?(:@preloaded_reserved_quantity)
                          @preloaded_reserved_quantity
    else
                          shop_orders.where(aasm_state: %w[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment on_hold fulfilled]).sum(:quantity)
    end
    stock - reserved_quantity
  end

  def out_of_stock?
    limited? && remaining_stock && remaining_stock <= 0
  end

  # Finality uses stock as the inventory left for the finale. Historical shop
  # fulfillments do not consume it, but outstanding orders and every fulfilled
  # raffle prize still do, including prizes from other draws or prize groups.
  def remaining_finality_stock
    return nil unless limited? && stock.present?

    outstanding = shop_orders.where(aasm_state: %w[pending awaiting_verification awaiting_verification_call awaiting_periodical_fulfillment on_hold])
    fulfilled_prizes = shop_orders.where(aasm_state: "fulfilled", id: Finality::RaffleSelection.select(:shop_order_id))
    stock - outstanding.or(fulfilled_prizes).sum(:quantity)
  end

  def current_event_purchases
    if instance_variable_defined?(:@preloaded_purchase_count)
      @preloaded_purchase_count
    else
      shop_orders.where(aasm_state: %w[awaiting_fulfillment fulfilled]).sum(:quantity)
    end
  end

  def display_purchase_count
    c = current_event_purchases
    c > 2 ? c : (past_purchases.to_i > 2 ? past_purchases : nil)
  end

  def old_prices
    versions.where(event: "update")
      .map { |v| v.object_changes&.dig("ticket_cost")&.first }
      .compact
      .uniq
  end

  def new_item?
    return false if is_a?(ShopItem::FreeStickers) || is_a?(ShopItem::TutorialNothing)

    created_at.present? && created_at > 7.days.ago
  end

  def expired?
    enabled_until.present? && enabled_until <= Time.current
  end

  def available_accessories
    accessories.where(type: "ShopItem::Accessory").enabled
  end

  def has_accessories?
    available_accessories.exists?
  end

  def available_modifiers_for_region(region_code)
    shop_item_modifiers.globally_enabled.ordered.select { |m| m.enabled_in_region?(region_code) }
  end

  def has_modifiers?
    shop_item_modifiers.globally_enabled.exists?
  end

  def meet_ship_require?(user)
    return true unless requires_ship?
    return false unless user.present?

    user.projects.with_ship_events_between(required_ships_start_date, required_ships_end_date).count >= required_ships_count
  end

  def blocked_in_country?(country_code)
    return false unless country_code.present? && blocked_countries.present?
    blocked_countries.include?(country_code.upcase)
  end

  def meet_achievement_require?(user)
    return true unless requires_achievement?
    return false unless user.present?

    requires_achievement.any? do |ach_slug|
      user.earned_achievement?(ach_slug.to_sym)
    end
  end

  def requires_achievement?
    requires_achievement.present?
  end

  def achievement_locked_for?(user)
    requires_achievement? && !meet_achievement_require?(user)
  end

  def required_achievement_objects
    requires_achievement.filter_map do |slug|
      Achievement.find(slug)
    rescue KeyError
      Rails.logger.warn("[ShopItem##{id}] requires unknown achievement slug: #{slug}")
      nil
    end
  end

  # True iff this item is gated by mission_shop_unlocks AND the user has not
  # completed (or been granted) any of the unlocking missions. Items with no shop_unlocks
  # are never mission-locked; mission_prize_only items are unlocked by
  # showing up via the redemption flow, not this gate. `empty?` reads preloaded
  # unlocks (the shop grid preloads them) and falls back to a query otherwise.
  def mission_locked_for?(user)
    return false if mission_shop_unlocks.empty?
    return true unless user
    (unlocking_missions.pluck(:id) & user.shop_unlocked_mission_ids).empty?
  end

  private

  def is_range_valid
    return unless required_ships_start_date.present? && required_ships_end_date.present?

    if required_ships_end_date < required_ships_start_date
      errors.add(:required_ships_end_date, "must be after start date")
    end
  end

  def sale_window_valid
    if sale_starts_at.present? && sale_ends_at.present? && sale_ends_at <= sale_starts_at
      errors.add(:sale_ends_at, "must be after the sale start")
    end
    if sale_step_percentage.positive? && sale_starts_at.blank?
      errors.add(:sale_starts_at, "is needed for the discount to drop per purchase")
    end
    if sale_min_percentage > sale_percentage.to_i
      errors.add(:sale_min_percentage, "can't be more than the starting sale percentage")
    end
  end

  def carousel_relevant_change?
    show_in_carousel? || saved_change_to_show_in_carousel?
  end

  def invalidate_shop_page_cache
    self.class.invalidate_shop_page_cache!
  end

  def fix_blacklist
    return unless blocked_countries.present?
    self.blocked_countries = blocked_countries.map(&:upcase).reject(&:blank?).uniq
  end

  def floor_ticket_cost
    self.ticket_cost = ticket_cost.floor if ticket_cost.present?
  end

  def clean_requires_achievement
    if requires_achievement.is_a?(Array)
      self.requires_achievement = requires_achievement.reject(&:blank?)
    end
  end

  def validate_achievement_slugs
    return unless requires_achievement.present?
    invalid = requires_achievement.reject { |s| Achievement.all_slugs.include?(s.to_sym) }
    errors.add(:requires_achievement, "contains invalid slugs: #{invalid.join(', ')}") if invalid.any?
  end
end
