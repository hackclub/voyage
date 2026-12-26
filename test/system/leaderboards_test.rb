# frozen_string_literal: true

require "application_system_test_case"

class LeaderboardsTest < ApplicationSystemTestCase
  setup do
    @user = create_veteran(name: "Hornet", username: "hornet", slack_id: "U0HORNET")
    create_project(user: @user)
    12.times do |n|
      maker = create_user(username: n.zero? ? "a-very-long-username-indeed-ok" : "maker#{n}",
                          streak_days: 40 - n, longest_streak_days: 60)
      LedgerEntry.grant!(user: maker, kind: :granted, coins: 500 - n, reason: "Test")
    end
    @user.update!(streak_days: 3)
    friends = User.where(username: %w[maker1 maker2 maker3 maker4]).to_a
    ours = create_circuit(@user, *friends, name: "The Night Shift With A Rather Long Circuit Name")
    ours.update!(current_streak: 4, best_streak: 4, completed_weeks_count: 12)
    others = create_circuit(create_user(username: "blue1"), create_user(username: "blue2"), name: "Blue Crew")
    # Settled, so the background tick these pages queue leaves the weeks alone.
    [ ours, others ].each do |circuit|
      circuit.weeks.create!(starts_on: CircuitWeek.current_starts_on - 7, status: :pending, settled_at: Time.current)
    end
    sign_in_as(@user)
  end

  test "the leaderboards page opens from its journal tab and switches between boards" do
    visit overview_path(book: "home")
    click_on "Leaderboards"

    assert_selector "#leaderboard-panel-streaks .leaderboard__row", count: 11
    assert_equal "/home?book=leaderboards", URI(current_url).request_uri
    assert_selector "#home-book-page-activity .noticeboard", visible: :visible
    settle
    assert_fits
    assert_follows_tenth_row
    screenshot "leaderboards-streaks"

    within("#home-book-page-leaderboards") { find("[role=tab]", text: "XP").click }
    assert_selector "#leaderboard-panel-xp .leaderboard__row", count: 11
    settle
    assert_fits
    screenshot "leaderboards-xp"

    within("#home-book-page-leaderboards") { find("[role=tab]", text: "Circuits").click }
    assert_selector "#leaderboard-panel-circuits .leaderboard__row.is-me", text: "The Night Shift"
    assert_selector "#leaderboard-panel-circuits .leaderboard__row.is-me", text: "+1 blue"
    assert_selector "#leaderboard-panel-circuits .leaderboard__row:not(.is-me)", text: "1 blue week"
    settle
    assert_fits
    screenshot "leaderboards-circuits"

    click_on "Weekly"
    assert_no_selector "#home-book-page-leaderboards", visible: :visible
    assert_selector "#home-book-page-weekly", visible: :visible
  end

  test "on a phone the leaderboards tab fits and the sheets still slide over the right page" do
    page.current_window.resize_to(390, 844)
    visit overview_path(book: "leaderboards")

    assert_selector "#leaderboard-panel-streaks .leaderboard__row", count: 11
    settle
    assert_fits
    tabs_bottom, book_bottom = page.evaluate_script(<<~JS)
      [".home-book__tabs", ".home-book__spread"].map((name) => document.querySelector(name).getBoundingClientRect().bottom)
    JS
    assert_operator tabs_bottom, :<=, book_bottom
    assert_follows_tenth_row
    screenshot "leaderboards-390"

    click_on "Circuit"
    assert_selector "#home-book-page-circuit", visible: :visible
    assert_selector "#home-book-page-leaderboards", visible: :visible
    settle
    screenshot "leaderboards-390-circuit"
    click_on "Leaderboards"
    assert_no_selector "#home-book-page-circuit", visible: :visible
  end

  private

  def settle = sleep(1)

  def assert_follows_tenth_row
    tenth, mine = page.evaluate_script(<<~JS)
      ["#leaderboard-panel-streaks ol:first-child > li:last-child", "#leaderboard-panel-streaks .leaderboard__mine .is-me"]
        .map((name) => document.querySelector(name).getBoundingClientRect().toJSON())
    JS
    assert_in_delta tenth["left"], mine["left"], 1
    assert_operator mine["top"], :>=, tenth["bottom"]
  end

  def assert_fits
    overflow = page.evaluate_script(<<~JS)
      (() => {
        const panel = document.getElementById("home-book-page-leaderboards")
        return panel.scrollWidth - panel.clientWidth
      })()
    JS
    assert_operator overflow, :<=, 0, "the leaderboards overflow sideways by #{overflow}px"
  end
end
