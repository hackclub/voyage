# frozen_string_literal: true

require "test_helper"
require_relative "../support/arcade_seeds"

# Ways shells could be paid wrongly: a run pays more than its game's reward, a refused or repeated finish pays,
# the weekly cap is passed or not reset on Monday, a game pays past its daily cap or stops short of it, shells
# count as coins, or another member's shells show up in the balance.
class SilverShellsTest < ActionDispatch::IntegrationTest
  include ArcadeSeeds

  BODIES = Rails.root.join("tmp/screenshots/arcade")
  TIDE = JSON.parse(Rails.root.join("test/fixtures/files/arcade/tide.json").read)["runs"].index_by { it["name"] }
  CRATES = JSON.parse(Rails.root.join("test/fixtures/files/arcade/crates.json").read)["runs"].index_by { it["name"] }

  setup { [ :fairgrounds, :silver_shells ].each { Flipper.enable(it) } }
  teardown { [ :fairgrounds, :silver_shells ].each { Flipper.disable(it) } }

  setup do
    @player = create_user(username: "player")
    sign_in_as(@player)
    FileUtils.mkdir_p(BODIES)
    travel_to Time.zone.local(2026, 12, 9, 12)
  end

  test "a verified run pays shells for its score, once, as shells and not coins" do
    coins = @player.coins
    run_id = finish("tide", TIDE["win"])
    assert_response :success
    assert_equal [ 7, ShellEntry::WEEKLY_CAP - 7 ], response.parsed_body.values_at("shells", "shells_left_this_week")
    File.write(BODIES.join("shells-reward.json"), response.body)

    finish_arcade(run_id, TIDE["win"]["moves"], score: 1, won: true)
    assert_response :conflict

    finish("crates", CRATES["cleared"])
    assert_equal 4, response.parsed_body["shells"]
    finish("crates", CRATES["short"])
    assert_equal 0, response.parsed_body["shells"]
    finish("tide", TIDE["win"].merge("moves" => TIDE["win"]["moves"].first(3)))
    assert_response :unprocessable_content

    assert_equal 11, @player.reload.shells
    assert_equal coins, @player.coins
    assert_equal [ 7, 4 ], @player.shell_entries.order(:id).map(&:amount)
    assert_equal 0, create_user(username: "other").shells
  end

  test "the weekly cap cuts the last reward short, pays nothing after, and resets on Monday" do
    @player.shell_entries.create!(kind: :arcade_reward, amount: ShellEntry::WEEKLY_CAP - 2, week: Date.new(2026, 12, 7))

    finish("tide", TIDE["win"])
    assert_equal [ 2, 0 ], response.parsed_body.values_at("shells", "shells_left_this_week")
    finish("tide", TIDE["win"])
    assert_equal [ 0, 0 ], response.parsed_body.values_at("shells", "shells_left_this_week")
    File.write(BODIES.join("shells-capped.json"), response.body)
    assert_equal ShellEntry::WEEKLY_CAP, @player.reload.shells

    travel_to Time.zone.local(2026, 12, 14, 0, 5)
    finish("tide", TIDE["win"])
    assert_equal [ 7, ShellEntry::WEEKLY_CAP - 7 ], response.parsed_body.values_at("shells", "shells_left_this_week")
    assert_equal [ Date.new(2026, 12, 14) ], @player.shell_entries.where(amount: 7).pluck(:week)
  end

  test "with the silver_shells flag off, runs pay nothing and the balance is hidden" do
    @player.shell_entries.create!(kind: :arcade_reward, amount: 12, week: Date.new(2026, 12, 7))

    get coins_path
    assert_select ".balance-popover__row", text: /Silver shells\s*12/
    File.write(BODIES.join("shells-popover.html"), css_select(".balance-popover").to_s)

    Flipper.disable(:silver_shells)
    finish("tide", TIDE["win"])
    assert_response :success
    assert_not_includes response.parsed_body.keys, "shells"
    assert_equal 12, @player.reload.shells

    get coins_path
    assert_select ".balance-popover__row", text: /Gems/
    assert_select ".balance-popover__row", text: /Silver shells/, count: 0

    Flipper.enable(:silver_shells)
    Flipper.disable(:fairgrounds)
    get coins_path
    assert_select ".balance-popover__row", text: /Silver shells/, count: 0
  end

  test "every run of a game pays until the game's daily cap, however many are started" do
    @player.update!(time_zone: "America/Los_Angeles")
    5.times { post arcade_start_path, params: { game: "tide" }, as: :json }
    assert response.parsed_body["paid"], "starting over costs nothing"

    paid = 4.times.map do
      finish("tide", TIDE["win"])
      response.parsed_body["shells"]
    end
    assert_equal [ 7, 7, 7, ShellEntry::DAILY_CAP - 21 ], paid

    post arcade_start_path, params: { game: "tide" }, as: :json
    assert_equal false, response.parsed_body["paid"]
    File.write(BODIES.join("shells-unpaid-start.json"), response.body)
    finish("tide", TIDE["win"])
    assert_response :success
    assert_not_includes response.parsed_body.keys, "shells"

    finish("crates", CRATES["cleared"])
    assert_equal 4, response.parsed_body["shells"], "each game has its own cap"
    assert_equal ShellEntry::DAILY_CAP + 4, @player.reload.shells

    travel_to Time.utc(2026, 12, 10, 7, 30)
    post arcade_start_path, params: { game: "tide" }, as: :json
    assert_equal false, response.parsed_body["paid"], "still the same day in the member's time zone"
    travel_to Time.utc(2026, 12, 10, 8, 5)
    finish("tide", TIDE["win"])
    assert_equal 7, response.parsed_body["shells"]
  end

  test "runs of a game open at the same time can't pass its daily cap together" do
    runs = 5.times.map { play_arcade("tide", TIDE["win"]["moves"], seed: TIDE["win"]["seed"]) }
    paid = runs.map do |run_id|
      finish_arcade(run_id, TIDE["win"]["moves"])
      response.parsed_body["shells"]
    end
    assert_equal [ 7, 7, 7, ShellEntry::DAILY_CAP - 21, 0 ], paid
  end

  private

  def finish(game, run)
    run_id = play_arcade(game, run["moves"], seed: run["seed"])
    finish_arcade(run_id, run["moves"], score: 1)
    run_id
  end
end
