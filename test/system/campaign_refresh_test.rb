# frozen_string_literal: true

require "application_system_test_case"
require_relative "../support/arcade_seeds"
require_relative "../support/arcade_steps"
require_relative "../support/fishing_hooks"

# Ways it could fail: the region panel, trail, voyager or journal keeps the old step after a run or a catch
# counts, a step that needs more than one run keeps its old meter, the finished board or the catch
# card is lost to a page load or the refresh, a hidden region panel opens over the Fairgrounds, the replaced
# panel's or trail's buttons stop working, the voyager is redrawn on the old step or not drawn at all, or one
# on an island without a campaign moves back to its start.
class CampaignRefreshSystemTest < ApplicationSystemTestCase
  include ArcadeSteps
  include ArcadeSeeds
  include FishingHooks

  setup { Flipper.enable(:fairgrounds) }
  teardown { Flipper.disable(:fairgrounds) }

  setup do
    @campaign = create_published_campaign
    @first, @second = @campaign.steps.order(:position).to_a
    @second.update!(descriptor: "Write it up")
    @player = create_user(username: "player")
  end

  test "a counted game updates the panel, trail, voyager and journal without a page load" do
    start_on(:play_arcade_game, requirement: 2)
    seed_arcade(TIDE_WIN["seed"])
    visit "/map/arcade"
    stub_games
    page.execute_script("document.querySelector(#{free_walk.to_json}).dataset.walkX = '12.0'")
    click_on "Tide Pop"

    click_on "Play"
    finish_tide(mount: 1)
    assert_selector "#{panel} [role=meter][aria-valuenow='1']", visible: :all
    assert_selector "#{panel} .campaign-route__caption", text: "Step 1 of 2", visible: :all

    click_on "New game"
    finish_tide(mount: 2)
    assert_selector "#{panel} .campaign-route__caption", text: "Step 2 of 2", visible: :all
    assert_selector ".campaign-summary", text: "Write it up", visible: :all
    assert_equal "12.0", page.evaluate_script("document.querySelector(#{free_walk.to_json}).dataset.walkX")
    assert_no_selector panel, visible: :visible
    assert_selector ".arcade-tide", text: "Final board"
    screenshot "campaign-refresh/finished-board"

    click_on "Games"
    within(".map-panel[data-region=arcade]") { click_on "Map" }
    open_region
    assert_on_second_step
    assert page.evaluate_script("Array.isArray(window.arcadeCalls)"), "the page didn't reload"
    screenshot "campaign-refresh/region-panel"

    find("#{trail} .map-trail__node[data-trail-index='#{@first.id}']").click
    assert_selector "#{panel} .campaign-scene__status--done"
  ensure
    unseed_arcade
  end

  test "a counted catch updates the panel" do
    start_on(:catch_fish)
    hooking(Fish.find("sardine").with(difficulty: 0), seed: 1) do
      visit "/map/fishing"
      assert_text "Hold to charge, let go to cast."
      stage = find(".fishing-spot__water")
      mouse = page.driver.browser.action
      mouse.move_to(stage.native, 0, 0).click_and_hold.perform
      sleep 0.5
      mouse.release.perform
      assert_selector ".fishing__alert", visible: :visible, wait: FishingController::BITE_MS.max / 1000 + 2
      mouse.move_to(stage.native, 0, 0).click.perform
      assert_selector ".fishing__result", visible: :visible, wait: 15
    end
    assert_selector "#{panel} .campaign-route__caption", text: "Step 2 of 2", visible: :all
    assert_selector ".fishing__result", visible: :visible
    screenshot "campaign-refresh/caught"

    within(".map-panel[data-region=fishing]") { click_on "Map" }
    open_region
    assert_on_second_step
  end

  private

  def start_on(kind, **attrs)
    @first.update!(kind: kind, descriptor: "Visit the islet", **attrs)
    CampaignEnrollment.start!(user: @player, campaign: @campaign.reload)
    sign_in_as(@player)
  end

  def finish_tide(mount:)
    assert eventually { mounts == mount }
    # ArcadePlay refuses shots faster than Arcade::Tide::MIN_MOVE_MS each.
    sleep TIDE_WIN["moves"].size * Arcade::Tide::MIN_MOVE_MS / 1000.0
    page.evaluate_async_script(STEP_ALL, TIDE_WIN["moves"])
    find(".arcade-tide").execute_script(<<~JS, { moves: TIDE_WIN["moves"], score: 1, won: true })
      this.textContent = "Final board"
      this.dispatchEvent(new CustomEvent("arcade:finished", { bubbles: true, detail: arguments[0] }))
    JS
    assert eventually { @player.arcade_runs.count == mount }
  end

  def open_region
    assert_current_path "/home"
    page.execute_script(<<~JS)
      document.querySelector("a[data-explore-region-param='1']").dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }))
    JS
    assert_current_path "/map/1"
  end

  def assert_on_second_step
    assert_selector "#{panel} .campaign-scene__task", text: "Write it up", visible: :visible
    assert_selector "#{trail} .map-trail__node--current[data-trail-index='#{@second.id}']", visible: :visible
    assert_selector "#{trail} .map-trail__node--here[data-trail-index='#{@second.id}']", visible: :visible
    node, walk = page.evaluate_script(<<~JS)
      (() => {
        const node = document.querySelector(".map-trail__node[data-trail-index='#{@second.id}']").dataset
        const walk = document.querySelector(".map-walk[data-walk-region-value='1']")
        return [[+node.mapX, +node.mapY], [+walk.dataset.walkX, +walk.dataset.walkY,
                walk.querySelector(".map-walk__sprite").getAttribute("visibility")]]
      })()
    JS
    assert_in_delta node[0], walk[0], 0.1
    assert_in_delta node[1], walk[1], 0.1
    assert_equal "visible", walk[2]
  end

  def free_walk = ".map-walk[data-walk-pinned-value=false]"

  def panel = ".map-panel[data-region='1']"

  def trail = ".map-trail-frame[data-region='1']"
end
