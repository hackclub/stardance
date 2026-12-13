require "test_helper"

class Seller::OrdersControllerTest < ActionDispatch::IntegrationTest
  include UserFactory

  PIXEL = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/p9sAAAAASUVORK5CYII=".freeze

  setup do
    @seller = create_user(slack_id: "U_SELLER", display_name: "the_seller")
    @buyer = create_user(slack_id: "U_BUYER", display_name: "the_buyer")
    @buyer.update!(has_gotten_free_stickers: true)

    item = ShopItem::HackClubberItem.new(
      name: "Handmade Patch", description: "Sold by a Hack Clubber", ticket_cost: 0, usd_cost: 5,
      payout_percentage: 50, enabled: true, seller: @seller
    )
    item.image.attach(io: StringIO.new(Base64.decode64(PIXEL)), filename: "px.png", content_type: "image/png")
    item.save!

    address = { "first_name" => "Orpheus", "last_name" => "Heidi", "line_1" => "1 Orbit Way", "city" => "Austin",
                "state" => "TX", "postal_code" => "78701", "country" => "US" }
    @order = @buyer.shop_orders.create!(shop_item: item, quantity: 1, frozen_address: address)
  end

  test "the order list shows the buyer's Slack ID" do
    sign_in @seller
    get seller_orders_path

    assert_response :success
    assert_select "td code", text: "U_BUYER"
  end

  test "the order page shows the buyer's Slack ID" do
    sign_in @seller
    get seller_order_path(@order)

    assert_response :success
    assert_select "a[href=?] code", "https://hackclub.slack.com/team/U_BUYER", text: "U_BUYER"
  end

  test "revealing the address renders the decrypted address" do
    sign_in @seller
    post reveal_address_seller_order_path(@order), as: :turbo_stream

    assert_response :success
    assert_select "turbo-stream[action=replace][target=address-content]"
    assert_includes response.body, "1 Orbit Way"
  end

  test "another seller cannot reveal the address" do
    other = create_user(slack_id: "U_OTHER", display_name: "other_seller")
    ShopItem::HackClubberItem.new(
      name: "Other Patch", description: "x", ticket_cost: 0, usd_cost: 5, payout_percentage: 50, enabled: true, seller: other
    ).tap { |i| i.image.attach(io: StringIO.new(Base64.decode64(PIXEL)), filename: "px.png", content_type: "image/png") }.save!

    sign_in other
    post reveal_address_seller_order_path(@order), as: :turbo_stream

    assert_response :not_found
  end
end
