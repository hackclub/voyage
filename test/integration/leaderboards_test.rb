# frozen_string_literal: true

require "test_helper"

class LeaderboardsTest < ActionDispatch::IntegrationTest
  setup do
    @user = create_user(username: "hornet")
    sign_in_as(@user)
  end

  test "streaks rank by current streak then longest, and leave out zeroes and hidden accounts" do
    create_user(username: "second", streak_days: 9, longest_streak_days: 9)
    create_user(username: "first", streak_days: 9, longest_streak_days: 30)
    create_user(username: "zero", streak_days: 0, longest_streak_days: 50)
    create_user(username: "gone", streak_days: 99, suspended_at: Time.current)
    create_user(username: "banned", streak_days: 98, hackatime_trust_level: User::HACKATIME_BANNED_LEVEL)
    create_user(username: nil, streak_days: 97)
    create_user(username: "shy", streak_days: 96, leaderboard_hidden: true)
    @user.update!(streak_days: 2, longest_streak_days: 2)

    get_boards

    assert_response :success
    assert_equal [ [ "1", "@first" ], [ "2", "@second" ], [ "3", "@hornet" ] ], rows("streaks")
    assert_select "#leaderboard-panel-streaks .leaderboard__row.is-me", count: 1, text: /@hornet/
    save_page "leaderboards"
  end

  test "a member outside the top 10 sees their own rank under it" do
    11.times { |n| create_user(username: "maker#{n}", streak_days: 20 + n) }
    @user.update!(streak_days: 3)

    get_boards

    assert_equal 11, rows("streaks").size
    assert_equal [ "12", "@hornet" ], rows("streaks").last
    assert_select "#leaderboard-panel-streaks .leaderboard__mine .leaderboard__row.is-me"
    assert_select "#leaderboard-panel-streaks .leaderboard__gap", text: "…"
  end

  test "rank 11 follows the top 10 with no gap" do
    10.times { |n| create_user(username: "maker#{n}", streak_days: 20 + n) }
    @user.update!(streak_days: 3)

    get_boards

    assert_equal [ "11", "@hornet" ], rows("streaks").last
    assert_select ".leaderboard__gap", count: 0
  end

  test "tied members get the same order in the list and in their own rank" do
    12.times { |n| create_user(username: "tied#{n}", streak_days: 5, longest_streak_days: 5) }
    late = create_user(username: "late", streak_days: 5, longest_streak_days: 5)
    sign_in_as(late)

    get_boards

    assert_equal [ "13", "@late" ], rows("streaks").last
  end

  test "xp adds up the ledger, subtracts reversals and ignores a zero total" do
    rich = create_user(username: "rich")
    grant(rich, 60)
    undone = create_user(username: "undone")
    entry = LedgerEntry.grant!(user: undone, kind: :approved, coins: 500)
    LedgerEntry.reverse!(entry, actor: rich)
    grant(@user, 25)

    get_boards

    assert_equal [ [ "1", "@rich" ], [ "2", "@hornet" ] ], rows("xp")
    assert_select "#leaderboard-panel-xp .leaderboard__row.is-me .leaderboard__score", text: /25 XP/
    assert_select "#leaderboard-panel-xp .leaderboard__row.is-me", text: /Level #{Keep.level_for(@user.reload.xp)}/
  end

  test "circuits show visible members only, and never a join code" do
    shy = create_user(username: "shy", leaderboard_hidden: true)
    listed = create_circuit(@user, shy, name: "Night Shift")
    listed.update!(current_streak: 4, best_streak: 4, completed_weeks_count: 6)
    alone = create_circuit(create_user(username: "alone"), name: "Solo")
    alone.update!(current_streak: 9)
    ended = create_circuit(create_user(username: "a1"), create_user(username: "a2"), name: "Ended")
    ended.update!(current_streak: 9, dissolved_at: Time.current)
    fresh = create_circuit(create_user(username: "b1"), create_user(username: "b2"), name: "Fresh")
    fresh.update!(current_streak: 0)

    get_boards

    assert_equal [ [ "1", "Night Shift" ] ], rows("circuits")
    assert_select "#leaderboard-panel-circuits .leaderboard__row.is-me"
    assert_select "#leaderboard-panel-circuits a[href=?]", profile_path("hornet")
    assert_select "#leaderboard-panel-circuits a[href=?]", profile_path("shy"), count: 0
    assert_no_match(/shy/, response.body)
    [ listed, alone, ended, fresh ].each { |circuit| assert_no_match(/#{circuit.join_code}/, response.body) }
  end

  test "circuits list blue weeks since the last missed week, below every circuit with a gold week" do
    gold = circuit_with_weeks("Gold", %i[completed])
    both = circuit_with_weeks("Both", %i[completed pending pending])
    circuit_with_weeks("Blue", %i[pending pending pending pending])
    circuit_with_weeks("Restarted", %i[pending pending missed pending])
    circuit_with_weeks("Missed", %i[pending missed])
    circuit_with_weeks("Running", %i[open])

    get_boards

    assert_equal [ [ "1", "Both" ], [ "2", "Gold" ], [ "3", "Blue" ], [ "4", "Restarted" ] ], rows("circuits")
    assert_equal [ "1 gold week", "1 gold week", "4 blue weeks", "1 blue week" ], circuit_scores
    assert_select "#leaderboard-panel-circuits .leaderboard__row:first-child .leaderboard__detail", text: "+2 blue"
    save_page "leaderboards-circuit-weeks"

    both.weeks.pending.oldest_first.first.update!(status: :missed)
    gold.weeks.completed.first.update!(status: :pending)
    [ both, gold ].each(&:recount_streak!)
    get_boards

    assert_equal %w[Blue Both Gold Restarted], rows("circuits").map(&:last)
  end

  test "a blue circuit outside the top 10 sees its own rank" do
    10.times { |n| circuit_with_weeks("Ahead #{n}", %i[pending pending]) }
    circuit_with_weeks("Level", %i[pending])
    circuit_with_weeks("Ours", %i[pending], members: [ @user, create_user(username: "friend") ])

    get_boards

    assert_equal [ "12", "Ours" ], rows("circuits").last
    assert_select "#leaderboard-panel-circuits .leaderboard__gap", count: 1
  end

  test "opting out hides a member from everyone straight away and still shows them their rank" do
    store = ActiveSupport::Cache::MemoryStore.new
    create_user(username: "ahead", streak_days: 12)
    create_user(username: "behind", streak_days: 4)
    @user.update!(streak_days: 8)
    grant(@user, 40)

    with_cache(store) do
      get_boards
      assert_equal %w[@ahead @hornet @behind], rows("streaks").map(&:last)

      patch settings_path, params: { show_on_leaderboards: "0" }
      assert_redirected_to settings_path(tab: "preferences")
      assert_predicate @user.reload, :leaderboard_hidden?

      get_boards
      assert_equal [ [ "1", "@ahead" ], [ "2", "@behind" ], [ "2", "@hornet" ] ], rows("streaks")
      assert_select "#leaderboard-panel-streaks .leaderboard__mine", text: /Hidden/
      assert_select "#leaderboard-panel-xp .leaderboard__mine", text: /Hidden/

      sign_in_as(User.find_by!(username: "behind"))
      get_boards
      assert_no_match(/hornet/, response.body)

      sign_in_as(@user)
      patch settings_path, params: { show_on_leaderboards: "1" }
      get_boards
      assert_equal %w[@ahead @hornet @behind], rows("streaks").map(&:last)
    end
  end

  test "super admins stay off every board and still see their own rank" do
    boss = create_user(username: "boss", role: :super_admin, streak_days: 50)
    grant(boss, 400)
    TbhGame.create!(user: boss, lifetime: 900)
    circuit_with_weeks("Staffed", %i[pending], members: [ @user, boss ])
    circuit_with_weeks("Bosses", %i[pending], members: Array.new(2) { |n| create_user(username: "chief#{n}", role: :super_admin) })
    @user.update!(streak_days: 2)
    create_user(username: "helper", role: :admin, streak_days: 1)

    get_boards
    assert_equal %w[@hornet @helper], rows("streaks").map(&:last)
    assert_equal [ "Staffed" ], rows("circuits").map(&:last)
    assert_no_match(/boss/, response.body)
    get settings_path(tab: "preferences")
    assert_select "input[type=checkbox][name=show_on_leaderboards]"

    sign_in_as(boss)
    get_boards
    assert_equal [ "1", "@boss" ], rows("xp").last
    assert_select "#leaderboard-panel-xp .leaderboard__mine", text: /Hidden/
    post tbh_sync_path, params: { leaderboard: true }, as: :json
    assert_empty response.parsed_body.dig("leaderboard", "rows")
    assert_equal true, response.parsed_body.dig("leaderboard", "hidden")
    get settings_path(tab: "preferences")
    assert_select "input[name=show_on_leaderboards]", count: 0
  end

  test "the tbh board follows the same switch" do
    TbhGame.create!(user: create_user(username: "ahead", leaderboard_hidden: true), lifetime: 900)
    TbhGame.create!(user: create_user(username: "other"), lifetime: 500)
    TbhGame.create!(user: @user, lifetime: 100)

    post tbh_sync_path, params: { leaderboard: true }, as: :json
    board = response.parsed_body["leaderboard"]
    assert_equal %w[@other @hornet], board["rows"].pluck("name")
    assert_equal 2, board["rank"]
    assert_equal false, board["hidden"]

    patch settings_path, params: { show_on_leaderboards: "0" }
    post tbh_sync_path, params: { leaderboard: true }, as: :json
    board = response.parsed_body["leaderboard"]
    assert_equal %w[@other], board["rows"].pluck("name")
    assert_equal 2, board["rank"]
    assert_equal true, board["hidden"]
  end

  test "saving another settings panel leaves the leaderboard choice alone" do
    @user.update!(leaderboard_hidden: true)

    patch settings_path, params: { notices: [ "" ] }

    assert_predicate @user.reload, :leaderboard_hidden?
    get settings_path(tab: "preferences")
    assert_select "input[type=checkbox][name=show_on_leaderboards]:not([checked])"
  end

  test "each empty board says how to get on it" do
    get_boards

    assert_select "#leaderboard-panel-streaks", text: /No streaks yet/
    assert_select "#leaderboard-panel-xp", text: /No XP yet/
    assert_select "#leaderboard-panel-circuits h3", count: 1
    assert_select ".leaderboard__row", count: 0
  end

  test "the journal links to the page and loads it only when it's opened" do
    get overview_path(book: "leaderboards")

    assert_select "#home-book-tab-leaderboards[aria-selected=true]", text: "Leaderboards"
    assert_select "#home-book-page-leaderboards:not([hidden]) turbo-frame[src=?][loading=lazy]", leaderboards_path
  end

  test "signed-out visitors can't open it" do
    delete sign_out_path
    get_boards

    assert_response :redirect
  end

  test "opening the address directly goes to the journal page" do
    get leaderboards_path

    assert_redirected_to overview_path(book: "leaderboards")
  end

  private

  def get_boards = get(leaderboards_path, headers: { "Turbo-Frame" => "leaderboards" })

  def rows(board)
    css_select("#leaderboard-panel-#{board} .leaderboard__row").map do |row|
      [ row.at_css(".leaderboard__rank").text.strip, row.at_css(".leaderboard__name").text.strip ]
    end
  end

  # Statuses run from the oldest week to the newest.
  def circuit_with_weeks(name, statuses, members: Array.new(2) { |n| create_user(username: "#{name.parameterize}-#{n}") })
    create_circuit(*members, name: name).tap do |circuit|
      statuses.reverse.each.with_index(1) do |status, ago|
        circuit.weeks.create!(starts_on: CircuitWeek.current_starts_on - (7 * ago), status: status)
      end
      circuit.recount_streak!
    end
  end

  def circuit_scores
    css_select("#leaderboard-panel-circuits .leaderboard__score").map { |score| score.children.first.text.strip }
  end

  def grant(user, coins) = LedgerEntry.grant!(user: user, kind: :granted, coins: coins, reason: "Test")

  def save_page(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  def with_cache(store)
    original = Rails.cache
    Rails.cache = store
    yield
  ensure
    Rails.cache = original
  end
end
