# frozen_string_literal: true

require "application_system_test_case"

class HeaderBalancesTest < ApplicationSystemTestCase
  # Firefox won't shrink a window below 500px, so the phone size is emulated in Chrome.
  driven_by :selenium, using: :headless_chrome, options: { name: :header_chrome }

  DEBT_LABEL = "Debt"

  setup do
    @item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun)
    @item.shop_item_regions.create!(region: :usa, hours: 1)
    @buyer = create_veteran(name: "Cornifer", address_first_name: "Corrin", address_last_name: "Mapwright",
                            address_line_1: "1 Crossroads Way", city: "Dirtmouth", state: "VT",
                            postal_code: "05401", country: "US")
  end

  teardown do
    page.driver.browser.execute_cdp("Emulation.clearDeviceMetricsOverride")
  end

  test "the coin chip drops by the order total and its popover lists every balance" do
    @buyer.update_columns(streak_days: 0, streak_freezes: 0)
    earned = @buyer.coins
    sign_in_as @buyer

    visit shop_path
    assert_selector ".band__chip--coins", text: earned.to_s
    assert_selector ".band__chip--gems", text: "0"
    assert_no_selector ".band__chip--shells"
    assert_no_selector ".band__chip--streak"
    shot "before_1440", 1440, 900
    shot "before_390", 390, 844

    viewport(1440, 900)
    place_order
    total = @buyer.shop_orders.sole.total_coins
    assert_operator total, :>, 0

    visit shop_path
    assert_selector ".band__chip--coins", text: (earned - total).to_s
    shot "after_1440", 1440, 900

    open_popover
    within ".balance-popover" do
      assert_row "Spendable", earned - total
      assert_no_text "Earned all-time"
      assert_row "Gems", 0
      assert_row "Streak", "0 days"
      assert_text "Each week with a counted day earns you one streak freeze."
    end
    shot "popover_1440", 1440, 900

    find("body").send_keys(:escape)
    assert_no_selector ".balance-popover"
    assert page.evaluate_script("document.activeElement.classList.contains('band__chip--coins')"),
           "Escape returns focus to the coin chip"

    shot "after_390", 390, 844
    open_popover
    popover = page.evaluate_script(<<~JS)
      (() => {
        const box = document.querySelector(".balance-popover").getBoundingClientRect()
        const dock = document.querySelector(".dock").getBoundingClientRect()
        return { left: box.left, right: box.right, bottom: box.bottom, dockTop: dock.top, width: innerWidth }
      })()
    JS
    assert_operator popover["left"], :>=, 0
    assert_operator popover["right"], :<=, popover["width"]
    assert_operator popover["bottom"], :<=, popover["dockTop"], "the popover clears the dock"
    shot "popover_390", 390, 844

    find("main").click(x: 10, y: 10)
    assert_no_selector ".balance-popover"
    assert_equal "false", find(".band__chip--coins")["aria-expanded"]
  end

  test "a member in debt sees zero to spend and the amount owed, never the gross, beside gem and streak chips" do
    place_order_as_buyer_then_reverse
    LedgerEntry.grant!(user: @buyer, kind: :high_quality)
    @buyer.update_columns(streak_days: 4, streak_freezes: 1)
    owed = @buyer.reload.debt_coins
    assert_operator owed, :>, 0

    sign_in_as @buyer
    visit shop_path
    assert_selector ".band__chip--coins[aria-label='0 coins to spend']", exact_text: "0"
    assert_selector ".band__chip--gems", text: "1"
    assert_selector ".band__chip--streak", text: "4 days"
    assert_no_selector ".band__chip--streak.chip--red"

    open_popover
    within ".balance-popover" do
      assert_row "Spendable", 0
      assert_row DEBT_LABEL, owed
      assert_row "Gems", 1
      assert_row "Streak", "4 days"
      assert_text "You have 1 streak freeze left."
    end
    shot "debt_popover_1440", 1440, 900
    screenshot "ui-edge-cases/debt-popover-1440"
    viewport(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    screenshot "ui-edge-cases/debt-popover-390"
  end

  test "extras over 15% of approved coins show as held in the popover and on the coin history page" do
    @buyer.update_columns(streak_days: 0, streak_freezes: 0)
    LedgerEntry.grant!(user: @buyer, kind: :slack_drop, coins: 30)
    held = 30 - (ShopItem.coins_for_hours(10) * LedgerEntry::EXTRAS_PERCENT).div(100)
    assert_equal held, @buyer.reload.held_coins

    sign_in_as @buyer
    visit shop_path
    viewport(MobileViewport::WIDTH, MobileViewport::HEIGHT)
    open_popover
    within(".balance-popover") do
      assert_row "Held", held
      assert_text "The rest is held until more work passes the fraud check."
    end
    screenshot "extras-hold/popover-390"

    click_on "About held coins"
    assert_text "they'll be released as spendable coins"
    screenshot "extras-hold/held-hint-390"
    click_on "About spendable coins"
    assert_text "You've earned and can spend these coins!"
    assert_no_text "they'll be released as spendable coins"

    visit coins_path
    assert_text "#{held} held"
    assert_text "#{held} coins are held because"
    screenshot "extras-hold/coins-390"
  end

  test "silver shells show in the popover only with the fairgrounds and silver_shells flags on" do
    @buyer.shell_entries.create!(kind: :arcade_reward, amount: 42, week: Quests::Weekly.week_of(Time.current))
    sign_in_as @buyer
    visit shop_path
    open_popover
    within(".balance-popover") { assert_no_text "Silver shells" }

    Flipper.enable(:fairgrounds)
    Flipper.enable(:silver_shells)
    visit shop_path
    open_popover
    within(".balance-popover") { assert_row "Silver shells", 42 }
    assert_selector ".band__chip--shells", text: "42"
    shot "popover_shells_1440", 1440, 900

    LedgerEntry.grant!(user: @buyer, kind: :granted, coins: 500, reason: "Wide balance")
    @buyer.update_columns(streak_days: 120)
    # The map adds the weather chip to the menu's side of the bar.
    visit overview_path
    assert_selector ".band .map-weather__chip"
    [ 1440, 1280, 1152, 1024, 960, 832, 390 ].each do |width|
      shot "shells_#{width}", width, 900
      left, right = page.evaluate_script(<<~JS)
        [...document.querySelectorAll(".band__side")].map((side) => {
          const boxes = [...side.children].map((child) => child.getBoundingClientRect()).filter((box) => box.width)
          return { left: Math.min(...boxes.map((box) => box.left)), right: Math.max(...boxes.map((box) => box.right)) }
        })
      JS
      assert_operator left["right"], :<=, right["left"], "the balances overlap the menu at #{width}px"
      assert_operator right["right"], :<=, width, "the menu leaves the page at #{width}px"
    end
  ensure
    Flipper.disable(:fairgrounds)
    Flipper.disable(:silver_shells)
  end

  test "the balance popover closes when keyboard focus leaves it, without pulling focus back" do
    sign_in_as @buyer
    visit shop_path
    open_popover

    find(".band__chip--coins").send_keys(:tab)
    assert_text "You've earned and can spend these coins!"
    find("button[aria-label='About spendable coins']").send_keys(:tab)

    assert_no_selector ".balance-popover"
    assert_equal "false", find(".band__chip--coins")["aria-expanded"]
    refute page.evaluate_script("document.activeElement.classList.contains('band__chip--coins')"),
           "focus stays where the Tab key sent it"
  end

  private

  def place_order
    visit shop_item_path(@item, region: "usa")
    click_on "Purchase"
    click_on "Ship here"
    click_on "Next"
    check "terms"
    fill_in "region_confirm", with: ShopItemRegion::LABELS.fetch("usa")
    click_on "Place order"
    assert_text "placed"
  end

  def place_order_as_buyer_then_reverse
    sign_in_as @buyer
    place_order
    over = @buyer.reload.spendable_coins + 5
    LedgerEntry.grant!(user: @buyer, kind: :granted, coins: -over, reason: "Approval reversed after spending")
  end

  def assert_row(label, value)
    assert_selector ".balance-popover__row", text: /\A#{Regexp.escape(label)}\s+#{Regexp.escape(value.to_s)}\z/
  end

  def open_popover
    find(".band__chip--coins").click
    assert_selector ".balance-popover"
    assert_equal "true", find(".band__chip--coins")["aria-expanded"]
  end

  def shot(name, width, height)
    viewport(width, height)
    screenshot "header-balances/#{name}"
  end

  def viewport(width, height)
    page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride",
                                    width:, height:, deviceScaleFactor: 1, mobile: width < 1100)
  end
end
