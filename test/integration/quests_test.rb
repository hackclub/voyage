# frozen_string_literal: true

require "test_helper"

class QuestsTest < ActionDispatch::IntegrationTest
  setup do
    @user = connected_user(name: "Cornifer")
    sign_in_as(@user)
  end

  test "a task counts real acts and marks itself done" do
    board = Quests.board(@user)
    ship = board.find { |task| task.key == "ship_one" } ||
           Quests::Standing.new(Quests.find("ship_one"), @user)

    assert_equal 0, ship.done
    assert_not ship.complete?

    LedgerEntry.grant!(user: @user, kind: :shipped)

    assert Quests::Standing.new(Quests.find("ship_one"), @user).complete?
  end

  test "progress is capped at what the task asked for" do
    3.times { |i| LedgerEntry.grant!(user: @user, kind: :shipped, source: create_project(user: @user)) }

    standing = Quests::Standing.new(Quests.find("ship_one"), @user)

    assert_equal 3, standing.done
    assert_equal 1, standing.counted
  end

  test "an internal quest is never on the board" do
    internal = Quests::INTERNAL.map(&:key)

    assert internal.any?
    assert_empty Quests.board(@user).map(&:key) & internal
  end

  test "the reship quest only comes up once a project has been rejected" do
    weeks = (0...Quests::CATALOGUE.length).map { |n| Date.current + n.weeks }
    keys = -> { weeks.flat_map { |on| Quests.board(@user, on: on).map(&:key) } }
    @user.update!(tour_seen_at: 1.week.ago, hackatime_token_expires_at: 1.year.from_now)
    project = create_shipped_project(user: @user)

    assert_not_includes keys.call, "revise_one"
    assert weeks.all? { |on| Quests.board(@user, on: on).size == Quests::ON_THE_BOARD }

    project.reject!(reviewer: create_reviewer, reason: "Needs a README.")

    assert_includes keys.call, "revise_one"

    week = weeks.find { |on| Quests.board(@user, on: on).any? { it.key == "revise_one" } }
    travel_to(week.noon) do
      get quest_board_path, headers: { "Turbo-Frame" => QuestBoardComponent::FRAME_ID }
    end
    assert_select "li", text: /Reship a rejected project/
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/quest_board_reship.html"), response.body)
  end

  test "an internal quest pays nothing of its own" do
    was = @user.coins
    project = create_shipped_project(user: @user)
    project.approve!(reviewer: create_reviewer, message: "Good.", justification: "Fine.")

    expected = was + LedgerEntry::COIN_VALUES.fetch("first_project_created") +
               LedgerEntry::COIN_VALUES.fetch("shipped") + LedgerEntry::COIN_VALUES.fetch("approved")

    assert_equal expected, @user.reload.coins
  end

  test "the second-project quest promises XP and no coins because a second project pays none" do
    create_project(user: @user)
    was = @user.reload.coins
    create_project(user: @user)
    assert_equal was, @user.reload.coins

    week = (0...Quests::CATALOGUE.length).find do |n|
      Quests.board(@user, on: Date.current + n.weeks).any? { it.key == "draft_two" }
    end
    travel_to(Time.current + week.weeks) do
      get quest_board_path, headers: { "Turbo-Frame" => QuestBoardComponent::FRAME_ID }
    end

    assert_response :success
    assert_select "li", text: /Start a second project/ do
      assert_select ".quests__reward", count: 1
      assert_select ".quests__reward--xp", text: "+#{Quests.find('draft_two').xp} XP"
    end
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/quest_board_xp.html"), response.body)
  end

  test "work that was rejected outranks everything else on offer" do
    project = create_shipped_project(user: @user, title: "Wayward Compass")
    project.reject!(reviewer: create_reviewer, reason: "The demo link 404s.")
    create_project(user: @user, title: "Lumafly Lantern")

    get overview_path

    assert_select ".next-step a[href=?]", project_path(project)
    assert_select ".next-step__body", text: /Wayward Compass/
  end

  test "the noticeboard shows real acts by real people once there are some" do
    other = create_user(name: "Iselda")
    LedgerEntry.grant!(user: other, kind: :shipped)

    get overview_path

    assert_select ".noticeboard__entry" do
      assert_select ".noticeboard__who", text: "Iselda"
      assert_select ".noticeboard__what", text: "shipped something"
    end
    assert_select ".noticeboard__empty", count: 0
  end

  test "noticeboard entries link to the project behind them" do
    other = create_user(name: "Iselda", username: "iselda")
    project = create_project(user: other, title: "Wayward Compass")
    LedgerEntry.grant!(user: other, kind: :shipped, source: project)

    get overview_path

    assert_select ".noticeboard__what", text: "shipped Wayward Compass"
    assert_select ".noticeboard__project[href=?]", project_path(project)
    File.write(Rails.root.join("tmp/noticeboard-linked.html"), css_select(".noticeboard").to_html)
  end

  test "admin grants stay off the noticeboard" do
    other = create_user(name: "Iselda")
    LedgerEntry.grant!(user: other, kind: :granted, coins: 5, actor: create_user(admin: true),
                 reason: "Ran the workshop.")

    get overview_path

    assert_select ".noticeboard__entry", count: 0
    assert_select ".noticeboard__empty"
  end
end
