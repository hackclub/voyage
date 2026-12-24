# frozen_string_literal: true

require "application_system_test_case"

class ShopOrderStatusTest < ApplicationSystemTestCase
  setup do
    item = ShopItem.create!(name: "Pocket Lantern", status: :hidden)
    @buyer = create_user(name: "Cornifer", address_line_1: "1 Crossroads Way", phone: "+1 802 555 0142")
    @order = ShopOrder.create!(user: @buyer, shop_item: item, item_name: item.name, quantity: 1, status: :placed,
                               region: "usa", unit_coins: 60, total_coins: 60, unit_gems: 1, total_gems: 1)
  end

  test "refunding from the fulfilment page refunds rather than fulfils" do
    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    visit fulfilment_order_path(@order)

    fill_in "refund_note", with: "Out of stock."
    fill_in "refund_internal_reason", with: "Supplier stopped making these."
    find("#refund_form").scroll_to(:center)
    screenshot "fulfilment_order_refund_form"
    accept_confirm { click_button "Refund" }
    assert_text "Refunded."
    assert_text "Supplier stopped making these."

    assert @order.reload.refunded?
    assert_equal "Out of stock.", @order.external_note
    assert_nil @order.fulfilled_at
    screenshot "fulfilment_order_refunded"
  end

  test "a fulfiller holds an order, then rejects it with a reason the buyer sees" do
    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    visit fulfilment_order_path(@order)
    screenshot "fulfilment_order_actions"

    fill_in "hold_reason", with: "Checking the address."
    click_on "Put on hold"
    assert_text "Held by Iselda: Checking the address."
    assert_no_button "Mark fulfilled"
    screenshot "fulfilment_order_on_hold"

    fill_in "reject_note", with: "This account shares an address with a banned one."
    accept_confirm { click_on "Reject order" }
    assert_text "Rejected."
    assert @order.reload.rejected?
    screenshot "fulfilment_order_rejected"

    sign_in_as @buyer
    visit inventory_path
    click_on "Orders"
    assert_text "This account shares an address with a banned one."
    screenshot "inventory_order_rejected"
  end

  test "rejecting returns the coins unless the do-not-return box is ticked" do
    LedgerEntry.grant!(user: @buyer, kind: :approved, coins: 100)
    assert_equal 40, spendable_coins_of(@buyer)

    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    visit fulfilment_order_path(@order)
    assert_unchecked_field "keep_coins"
    fill_in "reject_note", with: "Duplicate order."
    accept_confirm { click_on "Reject order" }
    assert_text "Rejected."

    assert @order.reload.rejected?
    refute @order.coins_kept
    assert_equal 0, @buyer.reload.spent_coins
    assert_equal 100, spendable_coins_of(@buyer)
  end

  test "rejecting with the do-not-return box ticked keeps the coins spent" do
    LedgerEntry.grant!(user: @buyer, kind: :approved, coins: 100)

    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    visit fulfilment_order_path(@order)
    fill_in "reject_note", with: "Address is undeliverable."
    check "Do not return coins"
    find("#reject_form").scroll_to(:center)
    screenshot "fulfilment_order_reject_keep_coins"
    accept_confirm { click_on "Reject order" }
    assert_text "Rejected."

    assert @order.reload.rejected?
    assert @order.coins_kept
    assert_equal 60, @buyer.reload.spent_coins
    assert_equal 40, spendable_coins_of(@buyer)
    screenshot "fulfilment_order_rejected_coins_kept"
  end

  test "a member without a verified ID sees why they can't buy, not a checkout" do
    item = ShopItem.create!(name: "Trail Compass", tier: :micro, kind: :fun)
    item.shop_item_regions.create!(region: :usa, hours: 1)
    sign_in_as create_veteran(name: "Zote", ysws_eligible: false, verification_status: "needs_submission",
                              address_line_1: "1 Crossroads Way", country: "US")

    visit shop_item_path(item, region: "usa")
    assert_text "You need to verify your identity with Hack Club Auth"
    assert_link "Verify my identity"
    assert_no_button "Purchase"
    screenshot "shop_item_unverified"
  end

  test "a fulfiller copies the address, fulfils, and moves to the next waiting order" do
    later = ShopOrder.create!(user: create_user(name: "Quirrel"), shop_item: @order.shop_item, item_name: "Pocket Lantern",
                              quantity: 1, status: :placed, region: "usa", unit_coins: 60, total_coins: 60,
                              unit_gems: 0, total_gems: 0)
    sign_in_as create_user(name: "Iselda", role: :fulfiller)
    visit fulfilment_root_path
    assert_selector "a[aria-current=page]", text: "To ship"
    assert_text "Quirrel"
    screenshot "fulfilment_queue"
    visit fulfilment_order_path(@order)

    assert_selector "address", text: "1 Crossroads Way"
    click_on "Copy address"
    assert_text "Address copied"
    click_on "Copy phone"
    assert_text "Phone copied"
    screenshot "fulfilment_order_placed"

    click_on "Mark fulfilled"
    assert_text "Marked fulfilled."
    assert_text "Next waiting: Pocket Lantern for Quirrel"
    screenshot "fulfilment_order_fulfilled"

    click_on "Next order →"
    assert_current_path fulfilment_order_path(later)
    assert_button "Mark fulfilled"
  end

  def spendable_coins_of(user)
    User.with_spendable_coins.find(user.id).selected_spendable_coins
  end
end
