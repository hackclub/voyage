# frozen_string_literal: true

require "application_system_test_case"
require "support/fake_hcb"

class CardGrantsSystemTest < ApplicationSystemTestCase
  include ActiveJob::TestHelper

  setup do
    Flipper.enable(:hcb_card_grants)
    @config = Rails.application.config.hcb
    @config.client_id = @config.client_secret = "test"
    @hcb = FakeHcb.new(self)
    stub_request(:get, hackatime_url("/api/v1/authenticated/me"))
      .to_return(status: 200, body: { trust_factor: { trust_level: "blue" } }.to_json,
                 headers: { "Content-Type" => "application/json" })
    @admin = create_user(admin: true, name: "Iselda")
    @item = ShopItem.create!(name: "Mechanical Keyboard Parts Grant", tier: :grant, kind: :grant, status: :active)
    @item.shop_item_regions.create!(region: :usa, hours: 1)
  end

  teardown do
    Flipper.disable(:hcb_card_grants)
    @config.client_id = @config.client_secret = nil
  end

  test "an admin sets up an item, approves a held order and sees it paid" do
    sign_in_as @admin
    visit admin_config_path
    assert_text "HCB isn't connected."
    assert_button "Connect"
    HcbConnection.connect!(user: @admin, access_token: "a", refresh_token: "r", expires_at: 2.hours.from_now)

    visit edit_admin_shop_item_path(@item)
    fill_in "Amount (USD)", with: "25.00"
    scroll_to find_field("Merchant IDs"), align: :center
    screenshot "card_grant_item_form"
    fill_in "Merchant IDs", with: Array.new(185) { format("%015d", it * 7_919) }.join("\n")
    check "Require pre-authorization"
    click_button "Save", match: :first
    assert_text "Item updated."
    assert_text "$25.00"
    screenshot "card_grant_item_long_list"
    visit versions_admin_shop_item_path(@item)
    screenshot "card_grant_item_versions"

    buyer = create_veteran(address_line_1: "1 Crossroads Way", country: "US", hackatime_user_id: "7",
                           hackatime_access_token: "tok", hackatime_token_expires_at: 1.hour.from_now)
    create_project(user: buyer).update!(integrity_trust_score: 5)
    order = ShopOrder.create!(user: buyer, shop_item: @item, item_name: @item.name, quantity: 2, status: :placed,
                              region: "usa", unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0,
                              card_grant_cents: 2_500, shipping_name: "Hornet", shipping_address: "1 Crossroads Way")
    order.auto_review!

    visit fulfilment_order_path(order)
    assert_text "scored below 8"
    screenshot "card_grant_order_held"

    @hcb.balance_cents = 0
    click_button "Approve"
    assert_text "Approved."
    perform_enqueued_jobs(only: CardGrantPayoutJob)
    visit fulfilment_order_path(order)
    assert_text "enough money"
    screenshot "card_grant_order_failed"

    @hcb.balance_cents = 10_000
    click_button "Send again"
    assert_text "The card grant is queued to send to HCB."
    perform_enqueued_jobs(only: CardGrantPayoutJob)
    visit fulfilment_order_path(order)
    assert_link "HCB ↗"
    screenshot "card_grant_order_paid"

    visit admin_config_path
    scroll_to find("h2, h3", text: "HCB", exact_text: true), align: :center
    screenshot "card_grant_config"
  end
end
