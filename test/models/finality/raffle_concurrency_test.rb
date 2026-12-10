require "test_helper"

class Finality::RaffleConcurrencyTest < ActiveSupport::TestCase
  # Separate connections must see committed records to exercise real row locks.
  self.use_transactional_tests = false

  setup do
    travel_to Finality.window.end + 1.day
    @admin = users(:one)
    @admin.grant_role!(:admin)
    @people = 6.times.map do |i|
      create_user(slack_id: "U_CONCURRENT_DRAW_#{i}", display_name: "concurrent_draw_#{i}", hca_linked: false)
    end
    @ships = @people.map do |person|
      ship = Post::ShipEvent.create!(body: "Concurrent draw test", uploading_attachments: true, certification_status: "approved")
      Post.create!(project: projects(:one), user: person, postable: ship, created_at: Finality.window.begin + 1.hour)
      ship
    end
  end

  teardown do
    Finality::RaffleSelection.delete_all
    Finality::RaffleEntry.delete_all
    Finality::RaffleDraw.delete_all
    PaperTrail::Version.where(item_type: [ "Finality::RaffleDraw", "Finality::RaffleSelection" ]).delete_all
    @ships&.each { |ship| ship.post.destroy! }
    @people&.each(&:destroy!)
    travel_back
  end

  test "simultaneous freeze, roll and reroll requests cannot duplicate results" do
    draws = race { Finality::RaffleDraw.freeze_pool!(actor: @admin) }
    assert_equal 1, draws.map(&:id).uniq.size
    assert_equal 1, Finality::RaffleDraw.count
    assert_equal 6, Finality::RaffleEntry.count

    counts = race { Finality::RaffleDraw.current.roll!(prize_key: "vip", actor: @admin) }
    assert_equal [ 0, 2 ], counts.sort
    draw = Finality::RaffleDraw.current
    assert_equal 2, draw.selections.active.count
    assert_equal 2, draw.selections.active.distinct.count(:user_id)

    previous = draw.selections.first
    replacements = race do
      Finality::RaffleDraw.current.reroll!(selection_id: previous.id, reason: "Staff review", actor: @admin)
    rescue Finality::RaffleDraw::Error => error
      error
    end
    assert_equal 1, replacements.count { |result| result.is_a?(Finality::RaffleSelection) }
    assert_equal 1, replacements.count { |result| result.is_a?(Finality::RaffleDraw::Error) }
    assert previous.reload.voided_at?
    assert_equal 3, draw.selections.count
    assert_equal 2, draw.selections.active.count
    assert_equal 1, previous.versions.where(event: "reroll_raffle_selection").count
  end

  test "simultaneous bulk rerolls replace each nonvalid winner only once" do
    draw = Finality::RaffleDraw.freeze_pool!(actor: @admin)
    SecureRandom.stub(:random_number, 0) { draw.roll!(prize_key: "vip", actor: @admin) }
    @ships[0..1].each { |ship| ship.update!(certification_status: "pending") }

    results = race { Finality::RaffleDraw.current.reroll_unverified!(prize_key: "vip", actor: @admin) }

    assert_equal [ 0, 2 ], results.map { |result| result[:removed] }.sort
    assert_equal [ 0, 2 ], results.map { |result| result[:selected] }.sort
    assert_equal 4, draw.selections.count
    assert_equal 2, draw.selections.active.count
    assert_equal 2, draw.selections.active.distinct.count(:user_id)
    assert_equal 2, PaperTrail::Version.where(item_type: "Finality::RaffleSelection", event: "reroll_raffle_selection").count
  end

  test "simultaneous prize order requests create one order per winner" do
    item = shop_items(:one)
    item.update!(name: "Concurrent prize", description: "Prize", type: "ShopItem::SpecialFulfillmentItem", ticket_cost: 500, enabled: true, limited: true, stock: 2)
    @people.each { |person| person.identities.create!(provider: "hack_club", uid: "prize-#{person.id}", access_token: "test-#{person.id}") }
    draw = Finality::RaffleDraw.freeze_pool!(actor: @admin)
    draw.roll!(prize_key: "vip", actor: @admin)

    HCAService.stub(:identity!, { "addresses" => [ { "country" => "US", "primary" => true } ] }) do
      results = race { Finality::RaffleDraw.current.create_prize_orders!(prize_key: "vip", shop_item_id: item.id, actor: @admin) }
      assert_equal [ 0, 2 ], results.sort
    end
    assert_equal 2, ShopOrder.where(user: @people).count
    assert_equal 2, draw.selections.where.not(shop_order_id: nil).count
    assert_equal 2, draw.selections.distinct.count(:shop_order_id)
    assert_equal 0, item.reload.remaining_finality_stock
  end

  private

  def race(&work)
    ready = Queue.new
    start = Queue.new
    threads = 2.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          work.call
        end
      end
    end
    2.times { ready.pop }
    2.times { start << true }
    threads.map(&:value)
  ensure
    threads&.each(&:join)
  end
end
