# frozen_string_literal: true

require "application_system_test_case"

class OrderWaitingStatesTest < ApplicationSystemTestCase
  setup do
    @item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun, stock: 5)
    @item.shop_item_regions.create!(region: :usa, hours: 1)
    @buyer = create_veteran(name: "Hornet", ysws_eligible: false, verification_status: "pending")
    @fulfiller = create_user(admin: true, name: "Iselda")
  end

  def order_for(status)
    ShopOrder.create!(user: @buyer, shop_item: @item, item_name: @item.name, quantity: 1, status: status,
                      region: "usa", unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0)
  end

  def full_page_screenshot(name)
    settle_the_screen
    path = Rails.root.join("tmp/screenshots/#{name}.png")
    FileUtils.mkdir_p(path.dirname)
    page.driver.browser.save_full_page_screenshot(path.to_s)
  end

  test "the buyer sees the next step for each waiting order, and a fulfiller sees the refund form" do
    waiting = order_for(:awaiting_verification)
    order_for(:on_hold)
    order_for(:placed).refund!(actor: @fulfiller, note: "This item only ships inside the United States.")
    widths = [ [ "desktop", 1280, 900 ], [ "phone", 375, 800 ] ]

    sign_in_as @buyer
    widths.each do |label, width, height|
      page.current_window.resize_to(width, height)
      visit inventory_path
      find("#inventory-tab-orders").click
      assert_link "Verify with Hack Club Auth", href: Rails.application.config.hack_club_auth.base_url
      assert_text "You don't need to do anything."
      assert_text "This item only ships inside the United States."
      full_page_screenshot "order-messages/inventory-#{label}"

      find_button("What On hold for review means").click
      bubble = find(".hint.is-open .hint__bubble", text: "Staff are checking your order before it's sent.")
      box = bubble.evaluate_script("(({ left, right, top, bottom }) => [left, top, innerWidth - right, innerHeight - bottom])(this.getBoundingClientRect())")
      assert box.all? { |gap| gap >= 0 }, "the explanation is cut off at #{width}px: #{box}"
      assert bubble.evaluate_script("(() => { const b = this.getBoundingClientRect(); return this.contains(document.elementFromPoint(b.x + b.width / 2, b.y + b.height / 2)) })()"),
             "something covers the explanation at #{width}px"
      screenshot "order-messages/status-hint-#{label}"
    end

    sign_in_as @fulfiller
    widths.each do |label, width, height|
      page.current_window.resize_to(width, height)
      visit fulfilment_order_path(waiting)
      full_page_screenshot "order-messages/fulfilment-waiting-#{label}"
      visit fulfilment_order_path(order_for(:placed))
      assert_field "refund_note"
      full_page_screenshot "order-messages/fulfilment-#{label}"
    end
  end
end
