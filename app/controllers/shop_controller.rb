# frozen_string_literal: true

# Region is read from URL, then session, and drives prices and availability throughout the shop.
class ShopController < ApplicationController
  include ShopRegionSelection
  REGIONS = ShopItemRegion::LABELS

  skip_before_action :require_authentication!, only: :show
  throttle_reads only: :show

  def full_bleed? = true
  def footer? = false

  # The shop renders its promo alongside the shop content.
  def promo? = false
  def promo_in_band? = false

  def show
    @region = chosen_region
    @coins_held = signed_in? ? current_user.spendable_coins : 0
    @gems_held = signed_in? ? current_user.spendable_gems : 0
    @items = ShopItem.listed_for(current_user).order(:kind).featured_first.gemmed_first.order(:tier, :name)
                     .with_region_data
                     .select { |item| item.region_row(@region)&.available? }
    @by_price = @items.sort_by { |item| [ item.featured? ? 0 : 1, item.gemmed? ? 0 : 1, item.price_in(@region), item.name ] }
    @kinds = ShopItem.kinds.keys
    @saved_ids = signed_in? ? current_user.saved_shop_items.pluck(:shop_item_id).to_set : Set.new
    @saved_items = signed_in? ? ShopItem.saved_by(current_user, region: @region) : []
    @script = Dialogue.scenario("shop")
                      .starring(shopkeeper: { name: "Annie", portrait: "/portraits/annie.png" })
    @tutorial_stickers = @items.find(&:tutorial_reward?) if current_user&.tutorial_reward_available?
  end

  def met_shopkeeper
    current_user.update_column(:shopkeeper_met_at, Time.current) unless current_user.shopkeeper_met_at?
    head :no_content
  end

  def skip_tutorial_stickers
    if current_user.decline_tutorial_reward!
      Notices.tutorial_hackatime_last_step(current_user) unless current_user.hackatime_connected?
      finish_walkthrough!
      redirect_to overview_path, notice: User::TUTORIAL_DONE_NOTICE
    else
      redirect_to shop_path
    end
  end
end
