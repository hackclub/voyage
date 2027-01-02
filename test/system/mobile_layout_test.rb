# frozen_string_literal: true

require "application_system_test_case"

class MobileLayoutTest < ApplicationSystemTestCase
  # Firefox won't shrink a window below 500px, so phones are emulated in Chrome.
  driven_by :selenium, using: :headless_chrome, options: { name: :mobile_chrome } do |options|
    options.add_emulation(device_metrics: { width: MobileViewport::WIDTH, height: MobileViewport::HEIGHT,
                                            pixelRatio: 2, touch: true, mobile: true })
  end

  setup do
    @overflows = []
    @maker = create_veteran(username: "cornifer", name: "Cornifer", address_line_1: "1 Crossroads Way")
    @project = create_project(user: @maker, title: "Map Inks")
    create_devlog(@project)
    [ [ "Pocket Lantern", :fun ], [ "Soldering Iron", :tools ], [ "Pico W", :hardware ],
      [ "Framework Laptop", :computers ], [ "Domain Grant", :grant ] ].each_with_index do |(name, kind), i|
      ShopItem.create!(name: name, tier: :micro, kind: kind).shop_item_regions.create!(region: :usa, hours: i + 1)
    end
  end

  test "signed-in pages fit a phone screen" do
    sign_in_as(@maker)

    {
      "home" => overview_path,
      "journal" => overview_path(book: "home"),
      "projects" => projects_path,
      "project" => project_path(@project),
      "new-project" => new_project_path,
      "shop" => shop_path,
      "shop-item" => shop_item_path(ShopItem.find_by!(name: "Pico W"), region: "usa"),
      "inventory" => inventory_path,
      "feed" => feed_path,
      "guides" => docs_path,
      "profile" => profile_path("cornifer"),
      "settings" => settings_path
    }.each do |name, path|
      visit path
      screenshot "mobile-#{name}"
      assert_fits_width name
    end
    assert_empty @overflows

    find("button[aria-label=Settings]").click
    assert_selector ".menu-panel--modal", visible: :visible
    screenshot "mobile-settings-menu"

    title = find(".menu-panel--modal .menu-panel__title").rect
    swipe(from: [ title.x + 20, title.y + 5 ], to: [ title.x + 20, title.y + 300 ])
    assert_no_selector ".menu-panel--modal", visible: :visible

    find("button[aria-label=Notifications]").click
    assert_selector ".menu-panel[data-panel=alerts]", visible: :visible
    screenshot "mobile-notifications"

    @maker.update!(hackatime_access_token: "tok_mobile", hackatime_token_expires_at: 1.day.from_now)
    visit project_path(@project)
    click_on "Ship"
    assert_selector "dialog.gate[open] .gate__panel", visible: :visible
    screenshot "mobile-ship-dialog"
  end

  test "a reviewer's dock fits every link on a phone" do
    sign_in_as(create_reviewer(username: "quirrel"))
    visit projects_path

    current = find(".dock__item.is-here .dock__label")
    assert current.evaluate_script("this.scrollWidth <= this.clientWidth"), "the current dock label is cut off"
    widths = all(".dock__item:not(.is-here) .dock__label").map { |label| label.evaluate_script("this.getBoundingClientRect().width") }
    assert_equal [ 1 ] * 5, widths.map(&:round)
    assert_selector ".dock__item[aria-current=page]", text: "Projects"
    assert_equal %w[Map Projects Shop Inventory Feed Guides],
                 all(".dock__item").map { |item| item.evaluate_script("this.textContent.trim()") }
    dock = find(".dock").rect
    assert_equal [ 0, MobileViewport::WIDTH, MobileViewport::HEIGHT ], [ dock.x, dock.width, dock.y + dock.height ].map(&:round)

    find("button.band__button[data-panel=settings]").click
    within(".menu-panel[data-panel=settings]") { assert_link "Admin", href: admin_root_path }
    screenshot "mobile-reviewer-dock"
    assert_fits_width "reviewer-projects"
    assert_empty @overflows
  end

  test "the band and dock clear a notch and home bar" do
    sign_in_as(@maker)
    page.driver.browser.execute_cdp("Emulation.setSafeAreaInsetsOverride", insets: { top: 47, bottom: 34 })
    visit projects_path

    band = find(".band__side", match: :first).rect
    dock = find(".dock").rect
    item = find(".dock__item", match: :first).rect
    assert_operator band.y, :>=, 47
    assert_equal MobileViewport::HEIGHT, (dock.y + dock.height).round
    assert_operator item.y + item.height, :<=, MobileViewport::HEIGHT - 34
    screenshot "mobile-notch"
  end

  test "the feed fits four tabs at 375px and prompts a new member to post a first devlog" do
    sign_in_as(create_user(username: "zote"))

    %w[light dark].each do |name|
      page.execute_script("document.cookie = 'theme=#{name}; path=/'")
      visit feed_path
      page.driver.browser.execute_cdp("Emulation.setDeviceMetricsOverride", width: 375, height: 812,
                                                                             deviceScaleFactor: 2, mobile: true)
      assert_equal 375, page.evaluate_script("innerWidth")
      tabs = find(".book__tabs")
      assert_equal %w[Latest Popular For\ you Projects], tabs.all(".tab").map(&:text)
      assert tabs.evaluate_script("this.scrollWidth <= this.clientWidth"), "the feed tabs scroll sideways"
      assert_selector ".feed-prompt", text: "Post your first devlog"
      assert_no_selector ".feed-aside", visible: :visible
      screenshot "feed/feed-list-375-#{name}"
      assert_fits_width "feed-#{name}"
    end
    assert_empty @overflows
  end

  test "a dismissed promo stays gone on the next page" do
    visit feed_path
    click_on "Maybe later"
    assert_no_selector ".voyage-promo"
    visit popular_feed_path
    assert_selector "nav[aria-label=Feed]"
    assert_no_selector ".voyage-promo", visible: :all
  end

  test "the landing page fits a phone screen" do
    visit root_path
    screenshot "mobile-landing"
    assert_fits_width "landing"
    assert_empty @overflows
  end

  private

  def swipe(from:, to:)
    browser = page.driver.browser
    browser.execute_cdp("Input.dispatchTouchEvent", type: "touchStart", touchPoints: [ { x: from[0], y: from[1] } ])
    5.times do |i|
      step = (i + 1) / 5.0
      browser.execute_cdp("Input.dispatchTouchEvent", type: "touchMove",
                          touchPoints: [ { x: from[0], y: from[1] + ((to[1] - from[1]) * step) } ])
    end
    browser.execute_cdp("Input.dispatchTouchEvent", type: "touchEnd", touchPoints: [])
  end

  def assert_fits_width(name)
    overflow = page.evaluate_script(<<~JS)
      (() => {
        const width = document.documentElement.clientWidth
        return [...document.querySelectorAll("body *")]
          .filter((el) => {
            const box = el.getBoundingClientRect()
            return box.width > 0 && box.right > width + 1 && getComputedStyle(el).position !== "fixed" &&
              !el.closest("[aria-hidden=true], .scroll-x, [data-overflow-ok]")
          })
          .slice(0, 5)
          .map((el) => `${el.tagName.toLowerCase()}.${[...el.classList].join(".")} right=${Math.round(el.getBoundingClientRect().right)}`)
      })()
    JS
    scroll_width = page.evaluate_script("document.documentElement.scrollWidth")
    client_width = page.evaluate_script("document.documentElement.clientWidth")

    return if scroll_width <= client_width

    @overflows << "#{name} scrolls sideways (#{scroll_width} > #{client_width}): #{overflow.join(', ')}"
  end
end
