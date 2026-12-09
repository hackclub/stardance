module Admin
  # The Finality ship-early event: who shipped on each bonus day, what their
  # bonus came to, and the raffle pool. Rules live in app/models/finality.rb.
  class FinalityController < Admin::ApplicationController
    def show
      authorize :finality

      @ship_events = Finality.ships.to_a
      @raffle_entry_ids = Finality.raffle_entry_ids
      @days = Finality::BONUS_RATES.map do |day, rate|
        on_day = @ship_events.select { |ship_event| Finality.ship_day(ship_event) == day }
        { day: day, rate: rate, ships: on_day.size, people: on_day.filter_map { |ship_event| ship_event.payout_recipient&.id }.uniq.size }
      end
      @bonus_paid = @ship_events.sum { |ship_event| Finality.bonus_entry(ship_event)&.amount.to_i }
      @unpaid_count = @ship_events.count { |ship_event| Finality.bonus_for(ship_event).to_i.positive? && Finality.bonus_entry(ship_event).nil? }
      @participant_count = @ship_events.select { |ship| @raffle_entry_ids.include?(ship.id) }.map { |ship| ship.post.user_id }.uniq.size
      @draw = Finality::RaffleDraw.current
      @prize = Finality.raffle_prize(params[:prize]) || Finality::RAFFLE_PRIZES.first
      @selections = @draw ? @draw.selections.includes(:user, :selected_by, :voided_by, :shop_order).order(created_at: :desc, id: :desc).to_a : []
      @entry_reviews = @draw.entry_review_counts(@selections.map(&:user_id)) if @selections.any?
      @active_selections = @selections.reject(&:voided_at?)
      @prize_selections = @active_selections.select { |selection| selection.prize_key == @prize[:key] }.index_by(&:slot)
      @valid_selections = @prize_selections.values.sort_by(&:slot).select do |selection|
        Finality::RaffleDraw.winner_status(@entry_reviews[selection.user_id], banned: selection.user.banned?) == :valid
      end
      @valid_winner_slack_ids = @valid_selections.filter_map { |selection| selection.user.slack_id.presence }
      @prize_order_count = @valid_selections.count { |selection| selection.shop_order_id.nil? }
      @prize_shop_items = ShopItem.enabled.order(:name)
      @available_count = @draw&.frozen_at? ? @draw.available_entry_counts.size : @participant_count
    end

    def award
      authorize :finality

      awarded = Finality.award_missing!
      ::PaperTrail::Version.create!(
        item_type: "User",
        item_id: current_user.id,
        event: "finality_bonus_award",
        whodunnit: current_user.id,
        object_changes: { awarded: awarded }.to_json
      )

      redirect_to admin_finality_path, notice: "Finality bonuses awarded: #{awarded}."
    end

    def freeze_pool
      authorize :finality

      draw = Finality::RaffleDraw.freeze_pool!(actor: current_user)
      redirect_to admin_finality_path, notice: "Entry pool frozen: #{draw.entry_count} entries from #{draw.participant_count} people.", status: :see_other
    rescue Finality::RaffleDraw::Error => error
      redirect_to admin_finality_path, alert: error.message, status: :see_other
    end

    def roll
      authorize :finality

      count = prepared_draw.roll!(prize_key: params[:prize_key], actor: current_user)
      redirect_to admin_finality_path(prize: params[:prize_key]), notice: "#{count} selections saved. Nobody has been notified.", status: :see_other
    rescue Finality::RaffleDraw::Error => error
      redirect_to admin_finality_path(prize: params[:prize_key]), alert: error.message, status: :see_other
    end

    def reroll
      authorize :finality

      replacement = prepared_draw.reroll!(selection_id: params[:selection_id], reason: params[:reason], actor: current_user)
      redirect_to admin_finality_path(prize: replacement.prize_key), notice: "Replacement saved and previous selection excluded. Nobody has been notified.", status: :see_other
    rescue Finality::RaffleDraw::Error => error
      redirect_to admin_finality_path(prize: params[:prize_key]), alert: error.message, status: :see_other
    end

    def reroll_unverified
      authorize :finality

      result = prepared_draw.reroll_unverified!(prize_key: params[:prize_key], actor: current_user)
      notice = "#{result[:removed]} invalid or unreviewed winners removed. #{result[:selected]} valid winners selected. " \
               "#{result[:unfilled]} spots remain empty. Nobody has been notified."
      redirect_to admin_finality_path(prize: params[:prize_key]), notice: notice, status: :see_other
    rescue Finality::RaffleDraw::Error => error
      redirect_to admin_finality_path(prize: params[:prize_key]), alert: error.message, status: :see_other
    end

    def create_prize_orders
      authorize :finality

      count = prepared_draw.create_prize_orders!(prize_key: params[:prize_key], shop_item_id: params[:shop_item_id], actor: current_user)
      redirect_to admin_finality_path(prize: params[:prize_key]),
                  notice: "#{count} free prize orders created in Awaiting periodical fulfillment. Existing orders were kept.", status: :see_other
    rescue Finality::RaffleDraw::Error => error
      redirect_to admin_finality_path(prize: params[:prize_key]), alert: error.message, status: :see_other
    end

    private

    def prepared_draw
      Finality::RaffleDraw.current || raise(Finality::RaffleDraw::Error, "Freeze the raffle entry pool first.")
    end
  end
end
