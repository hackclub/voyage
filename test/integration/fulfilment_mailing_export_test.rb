# frozen_string_literal: true

require "test_helper"
require "csv"

class FulfilmentMailingExportTest < ActionDispatch::IntegrationTest
  HEADERS = [ "First name", "Last name", "Address line 1", "Address line 2", "City", "State/Province",
              "Zip/Postal code", "Country", "Email", "Phone" ].freeze

  setup do
    @fulfiller = create_user(role: :fulfiller)
    @item = ShopItem.create!(name: "Sticker sheet", tier: :micro, kind: :fun, stock: 5)
    @buyer = create_user(name: "Ada Lovelace", email: "ada@example.com")
    @buyer.update!(phone: "+15550100")
  end

  test "a fulfiller downloads mailing rows for the filtered queue, split by column, and it is logged" do
    order(@buyer, status: :placed, shipping_name: "Ada Lovelace",
          shipping_address: "1 Analytical Way\nFlat 2\nSpringfield, IL, 62701\nUnited States")
    order(create_user(name: "Grace Hopper", email: "grace@example.com"), status: :approved,
          shipping_name: "Grace Hopper", shipping_address: "5 Cobol Court\nPortland, OR, 97201")
    order(@buyer, status: :placed, shipping_name: "Mary Ann Smith",
          shipping_address: "=HYPERLINK(\"http://x\")")
    order(@buyer, status: :fulfilled, shipping_name: "Ada Lovelace", shipping_address: "9 Done Road\nLondon, SW1A 1AA")

    sign_in_as @fulfiller
    get fulfilment_root_path(region: "usa")
    assert_select "a[href=?]", mailing_export_fulfilment_orders_path(region: "usa"), text: "Download mailing CSV"

    get mailing_export_fulfilment_orders_path(region: "usa")
    assert_response :success
    assert_equal "text/csv", response.media_type
    File.write(Rails.root.join("tmp/screenshots/fulfilment_mailing_export.csv"), response.body)

    csv = CSV.parse(response.body)
    assert_equal HEADERS, csv.first
    assert_equal 3, csv.size - 1

    assert_equal [ "Ada", "Lovelace", "1 Analytical Way", "Flat 2", "Springfield", "IL", "62701",
                   "United States", "ada@example.com", "'+15550100" ], csv[1]
    assert_equal [ "Grace", "Hopper", "5 Cobol Court", nil, "Portland", "OR", "97201", nil,
                   "grace@example.com", nil ], csv[2]
    assert_equal [ "Mary", "Ann Smith", "'=HYPERLINK(\"http://x\")", nil, nil, nil, nil, nil,
                   "ada@example.com", "'+15550100" ], csv[3]

    logged = AdminAction.find_by!(actor: @fulfiller, action: "orders.mailing_exported")
    assert_equal({ "region" => "usa" }, logged.details["filters"])
  end

  test "addresses without a state, postal code or comma keep their city and country" do
    order(@buyer, status: :placed, shipping_name: "Ada Lovelace", shipping_address: "8 Queen's Road\nCentral\nHong Kong")
    order(@buyer, status: :placed, shipping_name: "Ada Lovelace",
          shipping_address: "4 Elm Street\nApt 4, Block B\nAustin, TX\nUnited States")
    order(@buyer, status: :placed, shipping_name: "Ada Lovelace", shipping_address: "9 Mill Lane\nLondon, SW1A 1AA\nUnited Kingdom")

    sign_in_as @fulfiller
    get mailing_export_fulfilment_orders_path(region: "usa")
    csv = CSV.parse(response.body)

    assert_equal [ "8 Queen's Road", nil, "Central", nil, nil, "Hong Kong" ], csv[1][2..7]
    assert_equal [ "4 Elm Street", "Apt 4, Block B", "Austin", "TX", nil, "United States" ], csv[2][2..7]
    assert_equal [ "9 Mill Lane", nil, "London", nil, "SW1A 1AA", "United Kingdom" ], csv[3][2..7]
  end

  test "typed addresses without a country keep the last line with a comma as the locality" do
    order(@buyer, status: :placed, shipping_name: "Ada Lovelace",
          shipping_address: "1 Main St\nApt 2\nSpringfield, IL, 62704")

    sign_in_as @fulfiller
    get mailing_export_fulfilment_orders_path(region: "usa")

    assert_equal [ "1 Main St", "Apt 2", "Springfield", "IL", "62704", nil ], CSV.parse(response.body)[1][2..7]
  end

  test "members can't download mailing rows" do
    sign_in_as create_user
    get mailing_export_fulfilment_orders_path
    assert_response :not_found
  end

  private

  def order(user, **attrs)
    ShopOrder.create!(user: user, shop_item: @item, item_name: @item.name, quantity: 1, region: "usa",
                      unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0, **attrs)
  end
end
