# frozen_string_literal: true

require "application_system_test_case"

class TbhSystemTest < ApplicationSystemTestCase
  HIT_POINT = <<~JS
    (() => {
      const hit = document.querySelector(".map-tbh__hit")
      const box = hit.getBBox()
      const p = new DOMPoint(box.x + box.width * 0.5, box.y + box.height * 0.7).matrixTransform(hit.getScreenCTM())
      return [Math.round(p.x), Math.round(p.y), document.elementFromPoint(p.x, p.y)?.closest("a")?.className?.baseVal]
    })()
  JS

  setup do
    @clicker = sign_in_as(create_user(username: "clicker"))
  end

  test "buy max buys as many as the bank covers" do
    @clicker.create_tbh_game!(bank: 700, lifetime: 700, synced_at: Time.current)

    visit "/map/tbh"
    click_on "buy max"
    # 100 + 115 + 133 + 153 + 175 = 676; a sixth pile would cost 202 more.
    assert_selector ".tbh-shop__row[data-producer=pile] .tbh-shop__buy:not([disabled])", text: "×5 676"
    screenshot "tbh-buy-max"

    within(".tbh-shop__row[data-producer=pile]") { find(".tbh-shop__buy").click }
    assert_selector ".tbh-shop__row[data-producer=pile] [data-field=owned]", text: "5"
    assert_equal 5, @clicker.tbh_game.reload.owned("pile")
    assert_operator @clicker.tbh_game.bank, :<, 100
    screenshot "tbh-bought-max"
  end

  test "each producer shows what the next one makes and how long it takes to pay for itself" do
    @clicker.create_tbh_game!(bank: 1_000, lifetime: 1_000, prestige: 1, synced_at: Time.current,
                              producers: { "plush" => 1, "everything" => 40 }, upgrades: [ "plush_1" ])

    visit "/map/tbh"
    # 0.1 doubled by the upgrade, plus 10% for the prestige point; the second plush costs 18.
    assert_selector ".tbh-shop__row[data-producer=plush] .tbh-shop__gain", text: "+0.2/s each · pays off in 1.4 minutes"
    assert_selector ".tbh-shop__row[data-producer=pile] .tbh-shop__gain", text: "+1.1/s each · pays off in 1.5 minutes"
    click_on "buy 10"
    assert_selector ".tbh-shop__row[data-producer=plush] .tbh-shop__gain", text: "pays off in 1.4 minutes"
    screenshot "tbh-shop-gain"

    row = find(".tbh-shop__row[data-producer=everything]")
    row.execute_script("this.scrollIntoView({ block: \"center\", behavior: \"instant\" })")
    assert_match(/\A\+561\.000 trillion\/s each · pays off in \d+ years\z/, row.find(".tbh-shop__gain").text)
    assert row.evaluate_script("this.scrollWidth <= this.clientWidth")
    screenshot "tbh-shop-gain-largest"

    within(".tbh-shop__row[data-producer=pile]") { find(".tbh-shop__buy").click }
    assert_no_selector ".tbh-shop__row[data-producer=pile] .tbh-shop__gain", text: "1.5 minutes"
  end

  test "clicking the islet opens the clicker, and clicks buy a plush" do
    visit "/home"
    assert_selector ".overview--explored"

    x, y, hit = page.evaluate_script(HIT_POINT)
    assert_equal "map-tbh", hit, "the islet is covered at its click point"
    page.driver.browser.action.move_to_location(x, y).click.perform

    assert_current_path "/map/tbh"
    assert_selector ".map-panel[data-region=tbh]", text: "The tbh islet"
    assert_selector ".tbh-spot", visible: :visible
    assert_equal WorldMap::TBH_FRAME, page.evaluate_script("document.querySelector('.overview__stage-svg').getAttribute('viewBox')")
    assert_selector ".tbh-spot__bank", text: "0"
    screenshot "tbh-islet"

    click_on "upgrades"
    assert_selector ".tbh-shop__empty", visible: :visible, text: "Own 1 tbh plush or click the tbh 100 times in total"
    click_on "shop"

    creature = find(".tbh-spot__creature")
    15.times { creature.click }
    assert_selector ".tbh-spot__bank", text: "15"
    assert_selector ".tbh-burst"
    screenshot "tbh-clicked"

    within(".tbh-shop__row[data-producer=plush]") { find(".tbh-shop__buy:not([disabled])").click }
    assert_selector ".tbh-shop__row[data-producer=plush] [data-field=owned]", text: "1"
    assert_selector ".tbh-shop__row[data-producer=plush] [data-field=cost]", text: "18"
    assert_selector ".tbh-spot__rate", text: "0.1 per second"
    screenshot "tbh-bought"

    page.execute_script(<<~JS)
      window.__realFetch = window.fetch
      window.fetch = async (url, init) => url.includes("buy") ? new Response("", { status: 429 }) : window.__realFetch(url, init)
    JS
    within(".tbh-shop__row[data-producer=plush]") { find(".tbh-shop__buy").execute_script("this.disabled = false; this.click()") }
    assert_selector ".tbh-spot__away", text: "That didn't go through."
    page.execute_script("window.fetch = window.__realFetch")
    within(".tbh-shop__row[data-producer=plush]") { find(".tbh-shop__buy").execute_script("this.disabled = false; this.click()") }
    assert_selector ".tbh-spot__away", text: "You don't have enough tbhs for that yet."
    screenshot "tbh-buy-refused"

    click_on "upgrades"
    assert_selector ".tbh-shop__row[data-upgrade=plush_1]", visible: :visible, text: "tbh plush (polished)"
    assert_no_selector ".tbh-shop__row[data-producer=plush]", visible: :visible
    screenshot "tbh-upgrades"

    click_on "top collectors"
    assert_selector ".tbh-board__row.is-me", text: "@clicker", wait: 10
    assert_selector ".tbh-board__me", text: "You're ranked #1"
    screenshot "tbh-board"
    game = @clicker.tbh_game.reload
    assert_equal 1, game.owned("plush")
    assert_equal 15, game.manual_clicks
    assert_operator game.lifetime, :>=, 15, "15 clicks plus whatever the plush made meanwhile"

    within(".map-panel[data-region=tbh]") { click_on "Map" }
    assert_current_path "/home"
    assert_no_selector ".tbh-spot", visible: :visible
  end

  test "the count doesn't drop while a sync that carries clicks is in flight" do
    @clicker.create_tbh_game!(bank: 10, lifetime: 10, synced_at: Time.current)

    visit "/map/tbh"
    assert_selector ".tbh-board__row.is-me", visible: :all, text: "@clicker"
    assert_selector ".tbh-spot__bank", exact_text: "10"

    page.execute_script(<<~JS)
      const realFetch = window.fetch
      const released = new Promise((resolve) => { window.__release = resolve })
      window.__held = false
      window.fetch = async (url, init) => {
        const response = await realFetch(url, init)
        if (!String(url).includes("tbh/sync")) return response
        window.__held = true
        await released
        return response
      }
      const bank = document.querySelector(".tbh-spot__bank")
      window.__counts = []
      new MutationObserver(() => window.__counts.push(Number(bank.textContent)))
        .observe(bank, { childList: true, characterData: true, subtree: true })
    JS

    creature = find(".tbh-spot__creature")
    3.times { creature.click }
    assert_selector ".tbh-spot__bank", exact_text: "13"
    page.execute_script('document.dispatchEvent(new Event("visibilitychange"))')
    assert eventually { page.evaluate_script("window.__held") }, "the sync request was never sent"

    2.times { creature.click }
    assert_selector ".tbh-spot__bank", exact_text: "15"
    page.evaluate_async_script("setTimeout(arguments[0], 300)")
    screenshot "tbh-sync-in-flight"

    page.execute_script("window.__release()")
    assert_selector "[data-tbh-target=lifetime]", visible: :all, exact_text: "13"
    page.evaluate_async_script("setTimeout(arguments[0], 300)")
    assert_selector ".tbh-spot__bank", exact_text: "15"
    counts = page.evaluate_script("window.__counts")
    assert_equal counts.sort, counts, "the count went down during the sync"
    assert_equal 15, counts.last
  end

  test "a tab hidden for ten minutes shows what the server paid, not ten minutes at the full rate" do
    @clicker.create_tbh_game!(producers: { "pile" => 100 }, bank: 1_000, lifetime: 1_000, synced_at: Time.current)

    visit "/map/tbh"
    assert_selector ".tbh-spot__rate", text: "100 per second"
    assert_selector ".tbh-board__row.is-me", visible: :all, text: "@clicker"

    page.execute_script(<<~JS)
      Object.defineProperty(document, "hidden", { configurable: true, get: () => true })
      Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "hidden" })
      document.dispatchEvent(new Event("visibilitychange"))
      const now = performance.now.bind(performance)
      performance.now = () => now() + 600000
    JS
    @clicker.tbh_game.update_columns(synced_at: 10.minutes.ago)
    page.evaluate_async_script("requestAnimationFrame(() => requestAnimationFrame(arguments[0]))")
    assert_selector ".tbh-spot__bank", text: /\A1,\d{3}\z/
    screenshot "tbh-hidden"

    page.execute_script(<<~JS)
      Object.defineProperty(document, "hidden", { configurable: true, get: () => false })
      Object.defineProperty(document, "visibilityState", { configurable: true, get: () => "visible" })
      document.dispatchEvent(new Event("visibilitychange"))
    JS
    assert_selector ".tbh-spot__bank", text: /\A7,\d{3}\z/
    screenshot "tbh-returned"
    assert_in_delta 7_000, @clicker.tbh_game.reload.bank, 1_000
  end

  test "the prestige tab counts points and updates after a prestige" do
    @clicker.create_tbh_game!(bank: 100, lifetime: 16 * TbhGame::PRESTIGE_UNIT, prestige: 1, synced_at: Time.current)

    visit "/map/tbh"
    click_on "prestige"
    assert_selector "[data-tbh-target=points]", exact_text: "1"
    accept_confirm { click_on "Prestige for 1 points" }

    assert_selector "[data-tbh-target=points]", exact_text: "2"
    assert_equal 2, @clicker.tbh_game.reload.prestige
    screenshot "tbh-prestige-points"
  end

  test "a late-game save sees the new producers, large prices and the new tiers" do
    owned = Tbh::PRODUCERS.first(8).to_h { |p| [ p.key, 120 ] }.merge("multiverse" => 60, "timeline" => 12, "dream" => 1)
    tiers = Tbh::PRODUCERS.first(8).flat_map { |p| (1..4).map { |t| "#{p.key}_#{t}" } }
    @clicker.create_tbh_game!(producers: owned, upgrades: tiers, bank: 4e22, lifetime: 9e22, prestige: 30, synced_at: Time.current)

    visit "/map/tbh"
    assert_selector ".tbh-shop__row[data-producer=paradox]", visible: :visible
    assert_selector ".tbh-shop__row[data-producer=myth]", visible: :visible
    assert_no_selector ".tbh-shop__row[data-producer=law]", visible: :visible
    assert_selector ".tbh-shop__row[data-producer=dream] [data-field=cost]", text: "trillion"
    find(".tbh-shop__row[data-producer=myth]").execute_script("this.scrollIntoView({ block: 'center' })")
    screenshot "tbh-late-shop"

    click_on "buy 10"
    assert_selector ".tbh-shop__row[data-producer=myth] [data-field=cost]", text: "quadrillion"
    screenshot "tbh-late-shop-10"

    click_on "upgrades"
    assert_selector ".tbh-shop__row[data-upgrade=universe_5]", visible: :visible, text: "tbh universe (mythic)"
    assert_selector ".tbh-shop__row[data-upgrade=multiverse_4]", visible: :visible, text: "tbh multiverse (radiant)"
    screenshot "tbh-late-upgrades"

    click_on "prestige"
    assert_selector ".tbh-prestige__bonus"
    screenshot "tbh-late-prestige"

    @clicker.tbh_game.update!(producers: owned.merge("everything" => 250), upgrades: tiers + (1..7).map { |t| "everything_#{t}" })
    visit "/map/tbh"
    click_on "upgrades"
    assert_selector ".tbh-shop__row[data-upgrade=everything_8]", visible: :visible, text: "tbh everything (transcendent)"
    assert_selector ".tbh-shop__row[data-upgrade=everything_8] .tbh-shop__buy", text: "13.500 undecillion"
    find(".tbh-shop__row[data-upgrade=everything_8]").execute_script("this.scrollIntoView({ block: 'center' })")
    screenshot "tbh-worst-upgrade"

    page.driver.browser.manage.window.resize_to(390, 844)
    click_on "shop"
    find(".tbh-shop__row[data-producer=everything]").execute_script("this.scrollIntoView({ block: 'center' })")
    assert_selector ".tbh-shop__row[data-producer=everything] [data-field=cost]", text: "undecillion"
    screenshot "tbh-worst-shop-phone"
  end
end
