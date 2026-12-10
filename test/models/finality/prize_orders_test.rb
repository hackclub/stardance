require "test_helper"

class Finality::PrizeOrdersTest < ActiveSupport::TestCase
  setup do
    travel_to Finality.window.end + 1.day
    @admin = users(:one)
    @admin.grant_role!(:admin)
    @item = shop_items(:one)
    @item.update!(name: "Raffle prize", description: "Prize fulfillment", type: "ShopItem::SpecialFulfillmentItem",
                  ticket_cost: 500, enabled: true, default_assigned_user_id: @admin.id)
    @people = 4.times.map { |i| create_user(slack_id: "U_PRIZE_ORDER_#{i}", display_name: "prize_order_#{i}", verified: true) }
    @ships = @people.map do |person|
      ship = Post::ShipEvent.create!(body: "Prize ship", uploading_attachments: true, certification_status: "approved")
      Post.create!(project: projects(:one), user: person, postable: ship, created_at: Finality.window.begin + 1.hour)
      ship
    end
    @draw = Finality::RaffleDraw.freeze_pool!(actor: @admin)
    SecureRandom.stub(:random_number, 0) do
      @draw.roll!(prize_key: "vip", actor: @admin)
      @draw.roll!(prize_key: "artemis", actor: @admin)
    end
    @address = { "country" => "US", "primary" => true, "line_1" => "1 Test Street", "city" => "Test City", "postal_code" => "12345" }
  end

  teardown { travel_back }

  test "valid winners get free standard queued orders with addresses assignment and audit history" do
    assert_no_difference "LedgerEntry.count" do
      assert_difference "ShopOrder.count", 2 do
        with_addresses { assert_equal 2, create_orders }
      end
    end

    selections = @draw.selections.where(prize_key: "vip").includes(:shop_order)
    selections.each do |selection|
      order = selection.shop_order
      assert_equal selection.user_id, order.user_id
      assert_equal @item.id, order.shop_item_id
      assert_equal 1, order.quantity
      assert_equal 0, order.frozen_item_price
      assert_equal "awaiting_periodical_fulfillment", order.aasm_state
      assert_equal Time.current, order.awaiting_periodical_fulfillment_at
      assert_equal @address.merge("phone_number" => "+15555550123"), order.frozen_address
      assert_equal "US", order.region
      assert_equal "US", order.country
      assert_equal @admin.id, order.assigned_to_user_id
      assert_includes order.internal_notes, selection.label
      assert_equal @admin.id.to_s, order.versions.find_by!(event: "create_finality_prize_order").whodunnit
      assert_equal @admin.id.to_s, order.versions.find_by!(event: "queue_finality_prize_order").whodunnit
      assert_equal @admin.id.to_s, selection.versions.find_by!(event: "link_finality_prize_order").whodunnit
      assert Notifications::ShopOrders::StatusChanged.where(record: order).where("params ->> 'state' = ?", "awaiting_periodical_fulfillment").exists?
    end
    assert @draw.selections.where(prize_key: "artemis").all? { |selection| selection.shop_order_id.nil? }

    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count", "Notification.count" ] do
      with_addresses { assert_equal 0, create_orders }
    end
  end

  test "pending rejected banned and rerolled selections do not get orders" do
    @ships[0].update!(certification_status: "pending")
    @ships[1].update!(certification_status: "rejected")
    assert_no_difference "ShopOrder.count" do
      with_addresses { assert_equal 0, create_orders }
    end
    @ships[0..1].each { |ship| ship.update!(certification_status: "approved") }
    @people[0].update!(banned: true)
    @draw.selections.find_by!(user: @people[1]).update!(voided_at: Time.current, voided_by: @admin, void_reason: "Replace")
    assert_no_difference "ShopOrder.count" do
      with_addresses { assert_equal 0, create_orders }
    end
  end

  test "visitor ticket winners can receive one prize after buying the item" do
    @draw.selections.destroy_all
    @draw.roll!(prize_key: "kennedy", actor: @admin)
    previous_order = create_ordinary_order(user: @people.first, quantity: 1, state: "fulfilled")
    @item.update!(one_per_person_ever: true)

    assert_difference "ShopOrder.count", 4 do
      with_addresses { assert_equal 4, create_orders(prize_key: "kennedy") }
    end
    selection = @draw.selections.find_by!(user: @people.first)
    assert_not_equal previous_order.id, selection.shop_order_id
    assert_equal 1, selection.shop_order.quantity
    assert_equal 0, selection.shop_order.frozen_item_price
    assert selection.shop_order.awaiting_periodical_fulfillment?
    assert_equal @admin.id.to_s, selection.shop_order.versions.find_by!(event: "create_finality_prize_order").whodunnit
    assert_no_difference "ShopOrder.count" do
      with_addresses { assert_equal 0, create_orders(prize_key: "kennedy") }
    end

    ordinary_order = @people.first.shop_orders.new(shop_item: @item, quantity: 1, frozen_item_price: 0, frozen_address: @address)
    assert_not ordinary_order.valid?
    assert_includes ordinary_order.errors.full_messages, "You can only order #{@item.name} once per person."

    oversized_prize = @people.first.shop_orders.new(shop_item: @item, quantity: 2, frozen_address: @address,
                                                  redeeming_finality_selection: selection)
    assert_not oversized_prize.valid?
    assert_includes oversized_prize.errors[:quantity], "can only be 1 for #{@item.name} (once per person item)."
  end

  test "other raffle prizes still enforce the prior-purchase limit" do
    create_ordinary_order(user: @people.first, quantity: 1, state: "fulfilled")
    @item.update!(one_per_person_ever: true)

    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count", "Notification.count" ] do
      with_addresses do
        assert_match(/once per person/, assert_raises(Finality::RaffleDraw::Error) { create_orders }.message)
      end
    end
  end

  test "missing address rolls back the whole batch including audit records" do
    addresses = ->(token) { { "addresses" => token == "fake-token-U_PRIZE_ORDER_1" ? [] : [ @address ] } }
    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count", "LedgerEntry.count", "Notification.count" ] do
      HCAService.stub(:identity!, addresses) do
        error = assert_raises(Finality::RaffleDraw::Error) { create_orders }
        assert_match(/no saved shipping address/, error.message)
      end
    end
    assert @draw.selections.all? { |selection| selection.shop_order_id.nil? }
  end

  test "a batch can use exactly all remaining stock without double counting its orders" do
    @item.update!(limited: true, stock: 2)

    with_addresses { assert_equal 2, create_orders }

    assert_equal 0, @item.reload.remaining_stock
    assert_equal 2, @draw.selections.where(prize_key: "vip").where.not(shop_order_id: nil).count
  end

  test "historical shop fulfillments do not consume Finality stock or change normal checkout accounting" do
    create_ordinary_order(quantity: 2, state: "fulfilled")
    @item.update!(limited: true, stock: 2)
    assert_equal 0, @item.remaining_stock
    assert_equal 2, @item.remaining_finality_stock

    ordinary_order = @admin.shop_orders.new(shop_item: @item, quantity: 1, frozen_item_price: 0, frozen_address: @address)
    assert_not ordinary_order.valid?
    assert_includes ordinary_order.errors.full_messages, "#{@item.name} is out of stock."

    with_addresses { assert_equal 2, create_orders }
    assert_equal 2, @item.reload.stock
    assert_equal 0, @item.remaining_finality_stock
    assert_equal(-2, @item.remaining_stock)
    with_addresses { assert_equal 0, create_orders }

    assert_no_difference "ShopOrder.count" do
      with_addresses do
        assert_match(/0 available; 2 needed/, assert_raises(Finality::RaffleDraw::Error) { create_orders(prize_key: "artemis") }.message)
      end
    end
  end

  test "outstanding ordinary orders reserve Finality stock until refunded" do
    order = create_ordinary_order(quantity: 2, state: "on_hold")
    @item.update!(limited: true, stock: 3)

    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count", "Notification.count" ] do
      HCAService.stub(:identity!, ->(*) { flunk "Stock preflight should run before fetching addresses" }) do
        assert_match(/1 available; 2 needed/, assert_raises(Finality::RaffleDraw::Error) { create_orders }.message)
      end
    end

    order.take_off_hold!
    order.refund!
    with_addresses { assert_equal 2, create_orders }
    assert_equal 1, @item.reload.remaining_finality_stock
  end

  test "refunded raffle prizes release stock for another prize group" do
    @item.update!(limited: true, stock: 2)
    with_addresses { assert_equal 2, create_orders }
    @draw.selections.where(prize_key: "vip").each { |selection| selection.shop_order.refund! }

    with_addresses { assert_equal 2, create_orders(prize_key: "artemis") }
    assert_equal 0, @item.reload.remaining_finality_stock
  end

  test "stock and regional restrictions remain enforced with atomic batches" do
    @item.update!(limited: true, stock: 1)
    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count" ] do
      with_addresses do
        assert_match(/1 available; 2 needed/, assert_raises(Finality::RaffleDraw::Error) { create_orders }.message)
      end
    end
    @item.update!(limited: false, blocked_countries: [ "US" ])
    assert_no_difference "ShopOrder.count" do
      with_addresses do
        assert_match(/cannot be shipped/, assert_raises(Finality::RaffleDraw::Error) { create_orders }.message)
      end
    end
  end

  test "fulfilled raffle prizes still consume stock across prize groups" do
    with_addresses { assert_equal 2, create_orders(prize_key: "artemis") }
    @draw.selections.where(prize_key: "artemis").each { |selection| selection.shop_order.mark_fulfilled! }
    @item.update!(limited: true, stock: 2)

    assert_no_difference [ "ShopOrder.count", "PaperTrail::Version.count", "Notification.count" ] do
      HCAService.stub(:identity!, ->(*) { flunk "Stock preflight should run before fetching addresses" }) do
        error = assert_raises(Finality::RaffleDraw::Error) { create_orders }
        assert_match(/0 available; 2 needed/, error.message)
        assert_match(/Finality stock is 2, with 2 allocated/, error.message)
        assert_includes error.message, "shop item ##{@item.id}"
      end
    end

    @item.update!(stock: 4)
    with_addresses { assert_equal 2, create_orders }
    assert_equal 0, @item.reload.remaining_stock
  end

  test "orders require an admin frozen pool valid prize and enabled item" do
    assert_raises(Finality::RaffleDraw::Error) { create_orders(actor: @people.first) }
    assert_raises(Finality::RaffleDraw::Error) { create_orders(prize_key: "unknown") }
    assert_raises(Finality::RaffleDraw::Error) { create_orders(shop_item_id: nil) }
    @item.update!(enabled: false)
    assert_raises(Finality::RaffleDraw::Error) { create_orders }
    @item.update!(enabled: true)
    @draw.update!(frozen_at: nil)
    assert_raises(Finality::RaffleDraw::Error) { create_orders }
  end

  test "linked orders block rerolls until cancelled and free refunds do not create stardust" do
    with_addresses { create_orders }
    selection = @draw.selections.find_by!(user: @people.first)
    @ships.first.update!(certification_status: "returned")
    assert_raises(Finality::RaffleDraw::Error) do
      @draw.reroll!(selection_id: selection.id, reason: "Needs replacement", actor: @admin)
    end
    assert_raises(Finality::RaffleDraw::Error) { @draw.reroll_unverified!(prize_key: "vip", actor: @admin) }
    assert_nil selection.reload.voided_at
    order = selection.shop_order
    assert_no_difference "LedgerEntry.count" do
      order.refund!
    end
    @draw.reroll_unverified!(prize_key: "vip", actor: @admin)
    assert selection.reload.voided_at?
    assert_equal order.id, selection.shop_order_id
    assert order.reload.refunded?
  end

  private

  def create_ordinary_order(quantity:, state:, user: @admin)
    user.update!(has_gotten_free_stickers: true)
    user.shop_orders.create!(shop_item: @item, quantity: quantity, aasm_state: state,
                            frozen_item_price: 0, frozen_address: @address)
  end

  def create_orders(**overrides)
    @draw.create_prize_orders!(**{ prize_key: "vip", shop_item_id: @item.id, actor: @admin }.merge(overrides))
  end

  def with_addresses(&block)
    HCAService.stub(:identity!, { "addresses" => [ { "country" => "CA" }, @address ], "phone_number" => "+15555550123" }, &block)
  end
end
