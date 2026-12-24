# frozen_string_literal: true

require "application_system_test_case"
require_relative "../support/arcade_seeds"

# The shell is tested with a stub game registered from the test, since each real game ships in its own phase.
# Ways it could fail: the islet is covered or opens the wrong frame, the board lands under the panel, a tile
# doesn't mount its game or start a run, Escape closes the islet instead of going back, focus is lost on the
# way back, a run starts before Play is pressed, leaving a run with moves doesn't ask first or asks for one
# without moves, a map link to another region ends a run without asking, a finish is posted twice or not
# retried, or the best doesn't update.
module ArcadeSteps
  STUB_GAME = <<~JS
    const done = arguments[arguments.length - 1]
    const { imports } = JSON.parse(document.querySelector("script[type=importmap]").textContent)
    import(imports["@hotwired/stimulus"]).then(({ Controller }) => {
      window.arcadeCalls = []
      window.Stimulus.register("arcade-stub", class extends Controller {
        mount({ record, step }) {
          window.arcadeStep = step
          window.arcadeCalls.push(["mount", record.draws.length])
          this.element.textContent = `${record.draws.length} draws`
        }
        pause() { window.arcadeCalls.push(["pause"]) }
        resume() { window.arcadeCalls.push(["resume"]) }
      })
      document.querySelectorAll(".arcade-board").forEach((board) => { board.dataset.gameController = "arcade-stub" })
      done(true)
    }, (error) => done(String(error)))
  JS

  # Sends each move as its own step, as Tide Pop does, and returns how many draws came back.
  STEP_ALL = <<~JS
    const [moves, done] = arguments
    moves.reduce((chain, move) => chain.then((made) => window.arcadeStep([move]).then((draws) => made + draws.length)), Promise.resolve(0))
      .then(done, (error) => done(String(error)))
  JS

  def stub_games
    assert_equal true, page.evaluate_async_script(STUB_GAME)
  end

  def mounts = page.evaluate_script("window.arcadeCalls.filter(([call]) => call === 'mount').length")

  def assert_framed(view_box)
    framed = eventually { page.evaluate_script("document.querySelector('.overview__stage-svg').getAttribute('viewBox')") == view_box }
    assert framed, "the map is framed on #{view_box}"
  end

  def rect(selector)
    page.evaluate_script("document.querySelector(#{selector.to_json}).getBoundingClientRect().toJSON()")
  end
end

class ArcadeSystemTest < ApplicationSystemTestCase
  include ArcadeSteps
  include ArcadeSeeds

  HIT_POINT = <<~JS
    (() => {
      const hit = document.querySelector(".map-arcade__hit")
      const box = hit.getBBox()
      const p = new DOMPoint(box.x + box.width * 0.5, box.y + box.height * 0.6).matrixTransform(hit.getScreenCTM())
      return [Math.round(p.x), Math.round(p.y), document.elementFromPoint(p.x, p.y)?.closest("a")?.className?.baseVal]
    })()
  JS

  setup { [ :fairgrounds, :silver_shells ].each { Flipper.enable(it) } }
  teardown { [ :fairgrounds, :silver_shells ].each { Flipper.disable(it) } }

  TIDE_WIN = JSON.parse(Rails.root.join("test/fixtures/files/arcade/tide.json").read)["runs"].find { it["name"] == "win" }

  setup do
    @player = sign_in_as(create_user(username: "player"))
    seed_arcade(TIDE_WIN["seed"])
  end

  teardown { unseed_arcade }

  test "the islet lists the games, runs one in the shell, and Escape steps back to the list, then the map" do
    visit "/home"
    resize_viewport(1440, 900)
    assert_selector ".overview--explored"
    x, y, hit = page.evaluate_script(HIT_POINT)
    assert_equal "map-arcade", hit, "the islet is covered at its click point"
    page.driver.browser.action.move_to_location(x, y).click.perform

    assert_current_path "/map/arcade"
    assert_selector ".map-panel[data-region=arcade]", text: "Fairgrounds"
    assert_framed WorldMap::ARCADE_FRAME
    assert_equal [ "Not played" ] * 4, all(".arcade__tile [data-field=best]").map(&:text)
    assert_selector ".arcade__limit", text: "0 / #{ShellEntry::WEEKLY_CAP}"
    screenshot "arcade/islet-1440-list"

    stub_games
    click_on "Tide Pop"
    assert_selector ".arcade__game[data-game=tide] .arcade__title", text: "Tide Pop"
    assert_selector ".arcade__intro", text: "Mister Anchovy"
    assert_no_button "New game"
    assert focused?(".arcade__game[data-game=tide] [data-arcade-target=start]")
    assert_equal 0, @player.arcade_plays.count, "a run starts only when Play is pressed"
    screenshot "arcade/islet-1440-intro"

    click_on "Play"
    assert eventually { page.evaluate_script("window.arcadeCalls.some(([call, draws]) => call === 'mount' && draws === 45)") }
    assert focused?(".arcade-board[data-game=tide]")
    assert_board_in_panel
    screenshot "arcade/islet-1440-game"

    board = find(".arcade-tide")
    board.send_keys(:escape)
    assert_selector ".arcade__tile", count: 4
    assert focused?(".arcade__tile[data-game=tide]"), "a run with no moves ends without asking"

    click_on "Tide Pop"
    click_on "Play"
    assert eventually { mounts == 2 }
    # ArcadePlay refuses shots faster than Arcade::Tide::MIN_MOVE_MS each.
    sleep TIDE_WIN["moves"].size * Arcade::Tide::MIN_MOVE_MS / 1000.0
    assert_operator page.evaluate_async_script(STEP_ALL, TIDE_WIN["moves"]), :>, 0

    board.send_keys(:escape)
    assert_selector "dialog[open]", text: "End this run?"
    assert_equal [ "pause" ], page.evaluate_script("window.arcadeCalls").last
    screenshot "arcade/islet-1440-end-run"
    click_on "Keep playing"
    assert_no_selector "dialog[open]"
    assert_equal [ "resume" ], page.evaluate_script("window.arcadeCalls").last
    assert focused?(".arcade-board[data-game=tide]")
    assert_current_path "/map/arcade"

    page.execute_script(<<~JS)
      document.querySelector("a.map-region").dispatchEvent(new MouseEvent("click", { bubbles: true, cancelable: true }))
    JS
    assert_selector "dialog[open]", text: "End this run?"
    assert_current_path "/map/arcade"
    click_on "Keep playing"
    assert_selector ".arcade-tide", text: "45 draws"

    detail ={ moves: TIDE_WIN["moves"], score: 1, won: false }
    board.execute_script("this.dispatchEvent(new CustomEvent('arcade:finished', { bubbles: true, detail: arguments[0] }))", detail)
    assert_selector ".arcade__game[data-game=tide] [data-field=best]", visible: :all, text: "730"
    assert_selector ".toast.toast--success", text: "+7 silver shells"
    assert_selector ".band__chip--shells", text: "7"
    assert_selector ".arcade__limit", visible: :all, text: "7 / #{ShellEntry::WEEKLY_CAP}"
    screenshot "arcade/islet-1440-shells-toast"
    run = @player.arcade_runs.sole
    assert_equal [ "tide", 730, 19, true ], [ run.game, run.score, run.moves, run.won ]
    assert_equal 7, @player.shells

    click_on "New game"
    assert eventually { mounts == 3 }, "a finished run restarts without asking"
    board.execute_script("this.dispatchEvent(new CustomEvent('arcade:change', { bubbles: true }))")
    click_on "New game"
    click_on "End run"
    assert eventually { mounts == 4 }
    page.execute_script(<<~JS)
      window.finishAttempts = 0
      window.__realFetch = window.fetch
      window.fetch = (url, init) => url.includes("finish") ? (window.finishAttempts++, Promise.reject(new TypeError("offline"))) : window.__realFetch(url, init)
    JS
    board.execute_script("this.textContent = 'Final board'; this.dispatchEvent(new CustomEvent('arcade:finished', { bubbles: true, detail: { moves: [1], score: 10, won: false } }))")
    assert_selector ".toast", text: "Not saved"
    assert_equal 2, page.evaluate_script("window.finishAttempts")
    assert_selector ".arcade-tide", text: "Final board"
    page.execute_script("window.fetch = window.__realFetch")
    assert_equal 1, @player.arcade_runs.count

    click_on "Games"
    assert focused?(".arcade__tile[data-game=tide]"), "focus returns to the tile"
    assert page.evaluate_script("Array.isArray(window.arcadeCalls)"), "Games goes back without a page load"
    assert_selector ".arcade__tile[data-game=tide] [data-field=best]", text: "Best 730"
    find(".arcade__tile[data-game=tide]").send_keys(:escape)
    assert_current_path "/home"
    assert_no_selector ".map-panel[data-region=arcade]", visible: :visible
  end

  test "the board fits inside the panel at 1280x720 and 1024x768" do
    visit "/home"
    [ [ 1280, 720 ], [ 1024, 768 ] ].each do |width, height|
      resize_viewport(width, height)
      visit "/map/arcade"
      assert_framed WorldMap::ARCADE_FRAME
      screenshot "arcade/islet-#{width}-list"
      stub_games
      click_on "Tide Pop"
      click_on "Play"
      assert_selector ".arcade-board[data-game=tide]", visible: :visible
      assert_board_in_panel
      screenshot "arcade/islet-#{width}-game"
    end

    # Turbo caches the page through explore#reset, which leaves the islet's depth.
    page.execute_script("document.dispatchEvent(new Event('turbo:before-cache'))")
    assert_no_selector ".arcade-tide", visible: :visible
    assert_includes page.evaluate_script("window.arcadeCalls.map(([call]) => call)"), "pause"
  end

  # Ways it could fail: Play or the size tabs are cut off by the panel in a short window, the intro needs
  # scrolling, the demo shrinks to nothing, or the wider panel leaves the window.
  test "every game's intro fits the panel without scrolling at 1440x900, 1366x650 and 1024x640" do
    visit "/home"
    [ [ 1440, 900 ], [ 1366, 650 ], [ 1024, 640 ] ].each do |width, height|
      resize_viewport(width, height)
      visit "/map/arcade"
      assert_framed WorldMap::ARCADE_FRAME
      Arcade::GAMES.each_key do |game|
        find(".arcade__tile[data-game=#{game}]").click
        assert_selector ".arcade__game[data-game=#{game}] [data-arcade-target=start]", visible: :visible
        assert_intro_in_panel(game, width)
        screenshot "arcade/intro-#{game}-#{width}x#{height}"
        click_on "Games"
        assert_selector ".arcade__tile", count: 4
      end
    end
  end

  private

  def assert_intro_in_panel(game, width)
    section = ".arcade__game[data-game=#{game}]"
    card = rect(".map-panel[data-region=arcade] .map-panel__card")
    play = rect("#{section} [data-arcade-target=start]")
    demo = rect("#{section} .arcade-demo__screen")
    assert card["left"] >= 0 && card["right"] <= width, "the panel stays inside the window"
    assert play["bottom"] <= card["bottom"] && play["right"] <= card["right"], "#{game}: Play is inside the panel"
    assert_operator demo["height"], :>=, 150, "#{game}: the demo keeps a readable height"
    overflow = page.evaluate_script("(() => { const intro = document.querySelector(#{"#{section} .arcade__intro".to_json}); return intro.scrollHeight - intro.clientHeight })()")
    assert_operator overflow, :<=, 1, "#{game}: the intro needs no scrolling"
  end

  def resize_viewport(width, height)
    chrome = page.evaluate_script("[window.outerWidth - window.innerWidth, window.outerHeight - window.innerHeight]")
    page.current_window.resize_to(width + chrome[0], height + chrome[1])
  end

  def assert_board_in_panel
    card = rect(".map-panel[data-region=arcade] .map-panel__card")
    board = rect(".arcade-stage")
    assert_operator board["width"], :>, 400
    assert_operator board["height"], :>, 300
    assert board["left"] >= card["left"] && board["right"] <= card["right"], "the board stays inside the panel"
    assert board["top"] >= card["top"] && board["bottom"] <= card["bottom"], "the board stays inside the panel"
  end

  def focused?(selector)
    page.evaluate_script("document.activeElement.matches(#{selector.to_json})")
  end
end

class ArcadeMobileSystemTest < ApplicationSystemTestCase
  setup { [ :fairgrounds, :silver_shells ].each { Flipper.enable(it) } }
  teardown { [ :fairgrounds, :silver_shells ].each { Flipper.disable(it) } }

  include ArcadeSteps

  # Firefox won't shrink a window below 500px, so phones are emulated in Chrome.
  driven_by :selenium, using: :headless_chrome, options: { name: :mobile_chrome } do |options|
    options.add_emulation(device_metrics: { width: MobileViewport::WIDTH, height: MobileViewport::HEIGHT,
                                            pixelRatio: 2, touch: true, mobile: true })
  end

  test "on a phone the board opens in the panel, scrolled into view above the dock" do
    sign_in_as(create_user(username: "player"))
    visit "/map/arcade"
    assert_framed WorldMap::ARCADE_NARROW
    assert_selector ".arcade__tile", count: 4
    assert_selector ".arcade__limit", text: "0 / #{ShellEntry::WEEKLY_CAP}"
    find(".arcade__tile[data-game=tide]").execute_script("this.scrollIntoView({ block: 'center' })")
    screenshot "arcade/islet-390-list"

    stub_games
    click_on "Crate Hold"
    screenshot "arcade/islet-390-intro"
    click_on "Play"
    assert_selector ".arcade-board[data-game=crates]", visible: :visible
    board = rect(".arcade-stage")
    card = rect(".map-panel[data-region=arcade] .map-panel__card")
    assert eventually { rect(".arcade-stage")["bottom"] <= rect(".dock")["top"] }, "the board is scrolled above the dock"
    assert_operator rect(".arcade-stage")["top"], :>=, 0
    assert board["left"] >= card["left"] && board["right"] <= card["right"], "the board stays inside the panel"
    assert_operator board["height"], :>, 300
    assert_equal MobileViewport::WIDTH, page.evaluate_script("document.documentElement.scrollWidth"), "no sideways scroll"
    screenshot "arcade/islet-390-game"
  end
end
