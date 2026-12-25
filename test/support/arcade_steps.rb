# frozen_string_literal: true

module ArcadeSteps
  TIDE_WIN = JSON.parse(Rails.root.join("test/fixtures/files/arcade/tide.json").read)["runs"].find { it["name"] == "win" }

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
