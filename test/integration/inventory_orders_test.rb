# frozen_string_literal: true

require "test_helper"

class InventoryOrdersTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user
    @item = ShopItem.create!(name: "Trail cap", status: :hidden)
    @order = create_order(@user, created_at: Time.zone.local(2026, 9, 1, 10))
  end

  def create_order(user, **attrs)
    ShopOrder.create!({ user: user, shop_item: @item, item_name: @item.name, quantity: 1, status: :placed,
                        region: "usa", unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0 }.merge(attrs))
  end

  test "an order link lands on the inventory page that lists it" do
    sign_in_as(@user)

    get shop_order_path(@order)
    assert_redirected_to inventory_path(page: 1, anchor: dom_id(@order))

    Paged::DEFAULT_PER.times { |i| create_order(@user, created_at: Time.zone.local(2026, 9, 2) + i.minutes) }
    get shop_order_path(@order)
    assert_redirected_to inventory_path(page: 2, anchor: dom_id(@order))
  end

  test "someone else's order link is not found, unless you fulfil orders" do
    sign_in_as(create_user)
    get shop_order_path(@order)
    assert_response :not_found

    sign_in_as(create_user(admin: true))
    get shop_order_path(@order)
    assert_redirected_to fulfilment_order_path(@order)
  end

  test "every order status has its own explanation, and hint ids don't repeat across orders" do
    statuses = ShopOrder.statuses.keys - %w[placed]
    statuses.each { |status| create_order(@user, status: status) }
    noted = create_order(@user, status: :rejected, external_note: "Duplicate order.")
    sign_in_as(@user)
    get inventory_path

    ids = css_select(".order-progress .hint__bubble").map { |bubble| bubble["id"] }
    assert_equal (statuses.size + 2) * 2, ids.size
    assert_equal ids.uniq, ids
    css_select(".order-progress .hint").each do |hint|
      assert_equal hint.at_css("button")["aria-describedby"], hint.at_css(".hint__bubble")["id"]
      assert_predicate hint.at_css(".hint__bubble").text.strip, :present?
    end

    assert_select "##{dom_id(noted)} .hint__bubble", text: "Staff rejected this order. The shop's note says why."
    unnoted = @user.shop_orders.rejected.where(external_note: nil).sole
    assert_select "##{dom_id(unnoted)} .hint__bubble", text: "Staff rejected this order."
  end
end
