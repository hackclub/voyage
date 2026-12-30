# frozen_string_literal: true

require "test_helper"

class ShopRegionTest < ActionDispatch::IntegrationTest
  setup do
    @stickers = create_tutorial_reward
  end

  test "the signed-out shop places the promo with the shop content" do
    get shop_path

    assert_response :success
    assert_select ".shop-screen .shop-promo .voyage-promo", count: 1
    assert_select ".voyage-promo", count: 1
  end

  test "the tutorial reward keeps its purchase and skip actions" do
    sign_in_as(finished_tutorial)
    get shop_path

    assert_response :success
    assert_select ".tutorial-stickers__content .tutorial-stickers__actions a", text: "Buy stickers"
    assert_select ".tutorial-stickers__actions", text: /Skip/
    assert_select ".shop-promo", count: 0
  end

  def save_page(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  def finished_tutorial(**attrs)
    user = create_user(hackatime_user_id: SecureRandom.hex(4), hackatime_access_token: "ht_live", **attrs)
    create_tutorial_project(user)
    user
  end

  def buy_stickers(region)
    post shop_orders_path, params: { item_id: @stickers.id, region: region, quantity: 1 }
  end

  test "the header coin count drops by the sticker price when the stickers are bought" do
    user = sign_in_as(finished_tutorial(address_line_1: "1 Crossroads Way", country: "US"))
    get shop_path(region: "usa")
    assert_select ".band__chip--coins .tally", ShopItem::TUTORIAL_PRICE.to_s

    buy_stickers("usa")
    follow_redirect!

    assert_equal 0, user.reload.spendable_coins
    assert_select ".band__chip--coins .tally", "0"
    save_page("shop_region_header_after_stickers")
  end

  test "a member in Nepal gets the South Asia shop, and their stickers are not held for country" do
    user = sign_in_as(finished_tutorial(address_line_1: "1 Main Road", city: "Butwal", country: "NP"))
    get shop_path
    assert_select "#shop_region option[selected]", "South Asia"
    save_page("shop_region_nepal")

    buy_stickers("south_asia")

    order = user.shop_orders.sole
    assert_equal "south_asia", order.region
    assert_nil order.hold_reason
  end

  test "every country code has exactly one region" do
    codes = ShopItemRegion::REGION_CODES.values.flatten
    assert_equal codes.uniq, codes
    assert_equal TZInfo::Country.all_codes.sort, codes.sort
  end

  test "a visitor's claim form has no region select, and carries the region of the Cloudflare country header" do
    post start_onboarding_path, params: { email: "visitor@example.com" }
    get onboarding_path(step: "character"), headers: { "CF-IPCountry" => "GB" }

    assert_select "select[name=?]", "user[shop_region]", count: 0
    assert_select "input[type=hidden][name=?][value=?]", "user[shop_region]", "uk"
    save_page("shop_region_claim_form")
  end

  test "without a known country header the visitor's region is empty and the timezone map is there for the browser" do
    post start_onboarding_path, params: { email: "visitor@example.com" }
    get onboarding_path(step: "character"), headers: { "CF-IPCountry" => "XX" }

    assert_select "input[type=hidden][name=?]:not([value]), input[type=hidden][name=?][value='']",
                  "user[shop_region]", "user[shop_region]"
    assert_select "input[data-region-guess-zones-value*=?]", "Europe/London"
  end

  test "a signed-in member with no country from Hack Club Auth is asked for a region" do
    sign_in_as(create_newcomer)
    get onboarding_path(step: "character"), headers: { "CF-IPCountry" => "GB" }

    assert_select "select[name=?]", "user[shop_region]" do
      assert_select "option[selected][value=?]", "uk"
    end
    save_page("shop_region_claim_form_signed_in")
  end

  test "the picked region is kept on an account with no country from Hack Club Auth" do
    post start_onboarding_path, params: { email: "visitor@example.com" }
    patch onboarding_path(step: "character"), params: { user: { username: "quirrel", shop_region: "europe" } }
    assert_response :redirect

    newcomer = create_newcomer
    sign_in_as(newcomer)

    assert_equal "europe", newcomer.reload.shop_region
    assert_equal "europe", newcomer.home_region
  end

  test "a region picked as india before the rename is saved as south asia" do
    post start_onboarding_path, params: { email: "visitor@example.com" }
    patch onboarding_path(step: "character"), params: { user: { username: "quirrel", shop_region: "india" } }
    assert_response :redirect

    newcomer = create_newcomer
    sign_in_as(newcomer)

    assert_equal [ "quirrel", "south_asia" ], [ newcomer.reload.username, newcomer.shop_region ]
  end

  test "the picked region is dropped when Hack Club Auth already has a country" do
    post start_onboarding_path, params: { email: "visitor@example.com" }
    patch onboarding_path(step: "character"), params: { user: { username: "quirrel", shop_region: "europe" } }

    newcomer = create_newcomer
    sign_in_as(newcomer, address: { street_address: "1 Crossroads Way", locality: "Dirtmouth", country: "CA" })

    assert_nil newcomer.reload.shop_region
    assert_equal "canada", newcomer.home_region
  end

  test "a signed-in member with a country from Hack Club Auth sees no region select" do
    newcomer = create_newcomer(address_line_1: "1 Crossroads Way", country: "US")
    sign_in_as(newcomer, address: { street_address: "1 Crossroads Way", locality: "Dirtmouth", country: "US" })
    get onboarding_path(step: "character")

    assert_select "select[name=?]", "user[shop_region]", count: 0
  end

  test "a region outside the list is refused" do
    newcomer = sign_in_as(create_newcomer)
    patch onboarding_path(step: "character"), params: { user: { username: "quirrel", shop_region: "atlantis" } }

    assert_response :unprocessable_content
    assert_nil newcomer.reload.shop_region
  end

  test "a member with no address buys the stickers in their picked region, and the order waits for an address" do
    user = sign_in_as(finished_tutorial(shop_region: "uk"))

    get shop_path
    assert_select ".tutorial-stickers a[href=?]", shop_item_path(@stickers, region: "uk")

    get shop_item_path(@stickers, region: "uk")
    assert_select "#checkout button[data-action=?]", "checkout#next"
    save_page("shop_region_no_address_checkout")

    assert_difference -> { user.reload.spendable_coins }, -ShopItem::TUTORIAL_PRICE do
      buy_stickers("uk")
    end

    order = ShopOrder.last
    assert_equal "uk", order.region
    assert order.on_hold?
    assert_equal ShopOrder::NO_ADDRESS, order.hold_reason
    assert_nil order.shipping_address
    assert_redirected_to overview_path
    assert Notification.exists?(user: user, kind: :delivery, subject: order)

    get shop_order_path(order)
    follow_redirect!
    assert_response :success
    assert_select "#shop_order_#{order.id}"
    save_page("shop_region_order_without_address")
    assert_equal "pending", Airtable::TransactionRow.for(order)["Status"]

    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    get fulfilment_root_path
    assert_response :success
    get fulfilment_order_path(order)
    assert_response :success
    assert_select "body", text: /#{Regexp.escape(ShopOrder::NO_ADDRESS)}/
    save_page("shop_region_fulfilment_order_without_address")
  end

  test "a non-tutorial item still needs an address" do
    user = sign_in_as(finished_tutorial(shop_region: "uk"))
    LedgerEntry.grant!(user: user, kind: :approved, coins: 500)
    item = ShopItem.create!(name: "Mug", kind: :fun)
    item.shop_item_regions.create!(region: "uk", hours: 1)

    assert_no_difference -> { ShopOrder.count } do
      post shop_orders_path, params: { item_id: item.id, region: "uk", quantity: 1 }
    end
  end

  test "a suspended member's waiting order stays on hold when their address arrives" do
    user = sign_in_as(finished_tutorial(shop_region: "uk", verification_status: "verified"))
    buy_stickers("uk")
    order = ShopOrder.last
    user.update!(suspended_at: Time.current)

    sign_in_as(user, address: { street_address: "1 Crossroads Way", locality: "London", country: "GB" })

    order.reload
    assert_includes order.shipping_address, "1 Crossroads Way"
    assert order.on_hold?
    assert_equal User::SUSPENDED_HOLD_REASON, order.hold_reason
  end

  test "an address in another region fills the waiting order, keeps it on hold and tells the member" do
    user = sign_in_as(finished_tutorial(shop_region: "uk", verification_status: "verified"))
    buy_stickers("uk")
    order = ShopOrder.last

    sign_in_as(user, address: { street_address: "1 Crossroads Way", locality: "Dirtmouth", country: "US" })

    order.reload
    assert_includes order.shipping_address, "1 Crossroads Way"
    assert order.on_hold?
    assert_equal ShopOrder::ADDRESS_OUTSIDE_REGION, order.hold_reason
    assert order.region_mismatch?
    mismatch = Notification.where(user: user, subject: order).order(:created_at).last
    assert_match(/UK/, mismatch.body)
    assert_match(/USA/, mismatch.body)
  end

  test "an address in the same region fills the waiting order without a region notification" do
    user = sign_in_as(finished_tutorial(shop_region: "uk", verification_status: "verified"))
    buy_stickers("uk")
    order = ShopOrder.last

    assert_no_difference -> { Notification.where(user: user, subject: order).count } do
      sign_in_as(user, address: { street_address: "1 Crossroads Way", locality: "London", country: "GB" })
    end

    order.reload
    assert_includes order.shipping_address, "1 Crossroads Way"
    assert_not order.on_hold?
    assert_not order.region_mismatch?
  end

  test "signing in again does not repeat the region notification" do
    user = sign_in_as(finished_tutorial(shop_region: "uk", verification_status: "verified"))
    buy_stickers("uk")
    address = { street_address: "1 Crossroads Way", locality: "Dirtmouth", country: "US" }
    sign_in_as(user, address: address)

    assert_no_difference -> { Notification.where(user: user).count } do
      sign_in_as(user, address: address)
    end
  end
end
