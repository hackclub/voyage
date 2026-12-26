# frozen_string_literal: true

require "application_system_test_case"

class DialogErrorsTest < ApplicationSystemTestCase
  test "a ship refused by the server keeps the dialog open with the reason inside it" do
    maker = connected_user
    project = create_project(user: maker)
    stub_hackatime_for(project)
    sign_in_as(maker)

    visit project_path(project)
    click_on "Ship"
    assert_selector "#ship-form [type=submit]:not([disabled])"

    project.update!(repo_url: "https://github.com/maker/renamed")
    within("#ship-form") do
      choose "No", name: "project[used_tutorial]"
      check "I've tested it end to end and made sure there are no 404s or errors."
      check "I've checked that my screenshot shows the project running and isn't a logo."
      click_on "Ship"
    end

    assert_selector "#ship-error [role=alert]", text: /checks haven't finished/i
    assert_selector "#ship[open]"
    assert project.reload.draft?
    screenshot "ship_dialog_error"
  end

  test "an order refused by the server keeps the checkout open with the reason inside it" do
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun)
    region = item.shop_item_regions.create!(region: :usa, hours: 1)
    buyer = create_veteran(address_first_name: "Corrin", address_last_name: "Mapwright",
                           address_line_1: "1 Crossroads Way", city: "Dirtmouth", state: "VT",
                           postal_code: "05401", country: "US")
    sign_in_as(buyer)

    visit shop_item_path(item, region: "usa")
    click_on "Purchase"
    click_on "Ship here"
    click_on "Next"
    check "terms"
    fill_in "region_confirm", with: ShopItemRegion::LABELS.fetch("usa")

    region.update!(hours: 2)
    click_on "Place order"

    assert_selector "#shop-order-error [role=alert]", text: /price for this item changed/i
    assert_selector "#checkout[open]"
    assert_equal 0, buyer.shop_orders.count
    screenshot "checkout_dialog_error"
  end
end
