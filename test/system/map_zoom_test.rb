require "application_system_test_case"

class MapZoomTest < ApplicationSystemTestCase
  setup do
    @campaign = create_published_campaign(region_id: 1)
    @user = create_user(username: "bramric")
    sign_in_as @user
    page.driver.browser.manage.window.resize_to(1280, 800)
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1100)
  end

  test "a region zooms in with its panel and reactions, and Escape walks back out" do
    visit "/map/#{@campaign.region_id}"
    assert_selector ".map-panel", visible: :visible
    assert_selector ".emote-bar", visible: :visible
    assert_selector "svg.overview__stage-svg:not([viewBox='#{WorldMap::VIEW_BOX}'])"
    assert_no_selector ".map-panel__close"

    send_keys :escape
    assert_no_selector ".map-panel", visible: :visible
    assert_equal "/home", URI(current_url).request_uri
    assert_equal WorldMap::VIEW_BOX, page.evaluate_script("document.querySelector('.overview__stage-svg').getAttribute('viewBox')")
    assert_selector "image.map-art", count: WorldMap::STATES.size, visible: :all
    screenshot "map-art"

    page.execute_script("document.querySelector('a.map-region:not(.map-region--locked)').dispatchEvent(new MouseEvent('click', { bubbles: true, cancelable: true }))")
    assert_selector ".map-panel", visible: :visible
    assert_match(%r{/map/1\z}, current_url)
    send_keys :escape
    assert_no_selector ".map-panel", visible: :visible
    send_keys :escape
    assert_selector ".overview--explored"
    assert_selector ".emote-bar", visible: :visible
  end

  test "an island opens when its campaign is published, and plays its unlock once" do
    ferris_id = WorldMap.region_id("ferris-city")

    visit "/home"
    assert_selector "a.map-region--locked[href='/map/#{ferris_id}']"
    visit "/map/#{ferris_id}"
    assert_text "Secret prize"
    screenshot "map-locked-panel"

    create_published_campaign(region_id: ferris_id, title: "Lost-and-found")
    visit "/home"
    assert_selector ".map-unlock.is-opening[data-region='#{ferris_id}']", visible: :all
    screenshot "map-unlock"
    assert_no_selector ".map-unlock[data-region='#{ferris_id}']", visible: :all, wait: 5
    assert_selector "a.map-region:not(.map-region--locked)[href='/map/#{ferris_id}']"

    visit "/home"
    assert_no_selector ".map-unlock.is-opening", visible: :all
  end

  test "a forked campaign's map trail splits into its paths and joins again" do
    campaign = Campaign.create!(region_id: 2, title: "The Fork", description: "Two roads.",
                                badge_name: "Forker", badge_glyph: "⚑",
                                paths_attributes: [ { key: "low", position: 1, name: "The low road" },
                                                    { key: "high", position: 2, name: "The high road" } ])
    low, high = campaign.paths.to_a
    campaign.steps.create!(position: 1, kind: :ship_project, descriptor: "Ship first")
    campaign.steps.create!(position: 2, kind: :ship_project, descriptor: "Ship low", path: low)
    campaign.steps.create!(position: 3, kind: :write_devlogs, descriptor: "Write low", path: low)
    campaign.steps.create!(position: 4, kind: :ship_project, descriptor: "Ship high", path: high)
    campaign.steps.create!(position: 5, kind: :write_devlogs, descriptor: "Write it up")
    campaign.update!(reward_item: @campaign.reward_item)
    assert campaign.publish!
    CampaignEnrollment.create!(user: @user, campaign: @campaign, started_at: 1.day.ago, status: :completed)

    page.driver.browser.manage.window.resize_to(1440, 1000)
    visit "/map/2"
    within(".map-trail-frame[data-region='2']") do
      assert_selector ".map-trail__node", count: 6
      assert_selector ".map-trail__path line", count: 6, visible: :all
      assert_selector ".map-trail__node[aria-label='Step 2: Ship high, on The high road'] svg.icon"
      assert_selector ".map-trail__node[aria-label='Step 4: Write it up']"
    end
    nodes = all(".map-trail-frame[data-region='2'] .map-trail__node").to_h { |n| [ n["data-trail-index"], n.rect ] }
    shipped_low = nodes[campaign.steps.find_by!(descriptor: "Ship low").id.to_s]
    shipped_high = nodes[campaign.steps.find_by!(descriptor: "Ship high").id.to_s]
    assert_operator (shipped_low.y - shipped_high.y).abs, :>, 20
    covered = page.evaluate_script(<<~JS)
      [...document.querySelectorAll(".map-trail-frame[data-region='2'] .map-trail__node")].filter((node) => {
        const r = node.getBoundingClientRect()
        return !node.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2))
      }).map((node) => node.getAttribute("aria-label"))
    JS
    assert_empty covered, "trail stops hidden behind the panel"
    screenshot "map-trail-fork"
    page.driver.browser.manage.window.resize_to(1280, 800)

    CampaignEnrollment.create!(user: @user, campaign: campaign, started_at: Time.current, status: :active)
    CampaignEnrollment.create!(user: create_user(username: "wren"), campaign: campaign, started_at: Time.current, status: :active)
    visit "/map/2"
    assert_selector ".map-panel[data-region='2'] .campaign-scene__card .avatar-stack__link", count: 1
    first_step = find(".map-trail-frame[data-region='2'] .map-trail__node--current.map-trail__node--here")
    walk = find(".map-walk[data-walk-region-value='2']", visible: :all)
    assert_in_delta first_step["data-map-x"].to_f, walk["data-walk-x"].to_f, 0.1
    assert_in_delta first_step["data-map-y"].to_f, walk["data-walk-y"].to_f, 0.1
    assert_no_selector ".map-walk--active", visible: :all
    page.execute_script("document.querySelector('.map-walk[data-walk-region-value=\"2\"] .map-walk__ground').dispatchEvent(new MouseEvent('click', { bubbles: true, clientX: 200, clientY: 400 }))")
    assert_in_delta first_step["data-map-x"].to_f, walk["data-walk-x"].to_f, 0.1
    screenshot "map-voyager-pinned"
    within(".map-panel[data-region='2']") do
      titles = all(".campaign-route__stop").map { |stop| stop["title"] }
      assert_equal [ "Ship first", "Pick a path", "Write it up", campaign.reward_item.name ], titles
      assert_selector ".campaign-scene__task", text: "Ship first"
      assert_link "New project"
      screenshot "campaign-panel-fork"

      find(".campaign-route__stop[title='Write it up']").click
      assert_selector ".campaign-scene__view", text: "Write it up"
      assert_no_link "New project"

      send_keys :escape
      assert_link "New project"
    end
    assert_selector ".map-panel[data-region='2']", visible: :visible

    find(".map-trail-frame[data-region='2'] .map-trail__node[aria-label*='Ship high']").click
    within(".map-panel[data-region='2']") do
      assert_selector ".campaign-scene__view", text: "Ship high"
      assert_equal "true", find(".campaign-route__stop[title='Pick a path']")["aria-pressed"]
    end
    screenshot "campaign-panel-selected"
  end

  test "the island ribbon carries the campaign description behind an info button once started" do
    visit "/map/#{@campaign.region_id}"
    within(".map-panel[data-region='#{@campaign.region_id}']") do
      assert_text @campaign.description
      assert_no_selector ".map-panel__info"
      click_on "Start campaign"
    end
    within(".map-panel[data-region='#{@campaign.region_id}']") do
      assert_no_selector ".campaign-scene__description"
      assert_no_selector ".campaign-scene__line", text: @campaign.description
      find(".map-panel__info .hint__button").click
      assert_selector ".map-panel__info .hint__bubble", text: @campaign.description, visible: :visible
    end
    screenshot "campaign-panel-info"
  end

  test "a long campaign scrolls inside the panel" do
    campaign = Campaign.create!(region_id: 2, title: "The Long Road", description: "Many steps.",
                                badge_name: "Walker", badge_glyph: "⚑")
    14.times { |i| campaign.steps.create!(position: i + 1, kind: :ship_project, descriptor: "Ship #{i + 1}") }
    campaign.update!(reward_item: @campaign.reward_item)
    assert campaign.publish!
    CampaignEnrollment.create!(user: @user, campaign: @campaign, started_at: 1.day.ago, status: :completed)

    visit "/map/2"
    within(".map-panel[data-region='2']") do
      assert_selector ".campaign-route__stop", count: 15
      panel = find(".map-panel__card").rect
      assert_operator panel.y + panel.height, :<=, page.evaluate_script("window.innerHeight")
    end
    screenshot "campaign-panel-long"
  end
end
