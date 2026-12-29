# frozen_string_literal: true

require "application_system_test_case"

class ReviewDecisionPanelTest < ApplicationSystemTestCase
  test "approve stays on screen under a hardware checklist on a laptop-height window" do
    project = create_shipped_project(project_type: :hardware, platforms: [], hackatime_names: %w[board])
    record_ship_hours(project, seconds: 11_160)
    6.times { create_devlog(project) }
    sign_in_as create_reviewer
    page.current_window.resize_to(1440, 740)

    visit review_project_path(project, review_kind: "approve")
    assert_text "Hardware checklist"
    assert_no_field "AI time at a third"
    approve = find(".review-decision").find_button("Approve")
    assert_in_view approve

    execute_script("window.scrollTo(0, 400)")
    assert_in_view approve

    execute_script("window.scrollTo(0, 0); document.querySelector('.review-decision').scrollTop = 10000")
    assert_in_view approve
    screenshot "review-page/decision-hardware"
  end

  test "the decision panel ends above the dock before and after it sticks, and under a notice" do
    project = create_shipped_project(project_type: :hardware, platforms: [], hackatime_names: %w[board])
    record_ship_hours(project, seconds: 11_160)
    6.times { create_devlog(project) }
    sign_in_as create_reviewer

    [ [ 1400, 1014 ], [ 1440, 740 ] ].each do |width, height|
      page.current_window.resize_to(width, height)
      visit review_project_path(project, review_kind: "approve")
      approve = find(".review-decision").find_button("Approve")
      assert_above_dock approve

      execute_script("window.scrollTo(0, 400)")
      assert_above_dock approve
      screenshot "review-page/decision-above-dock-#{width}"
    end

    execute_script(<<~JS)
      window.scrollTo(0, 0)
      const notice = document.createElement("div")
      notice.style.height = "80px"
      document.querySelector("#main").prepend(notice)
      window.dispatchEvent(new Event("resize"))
    JS
    assert_above_dock find(".review-decision").find_button("Approve")
  end

  test "hovering the coin total shows coins from hours and from devlogs" do
    project = create_shipped_project(hackatime_names: %w[thing])
    record_ship_hours(project, seconds: 10_080)
    3.times { create_devlog(project) }
    devlog_coins = project.reload.unpaid_devlog_coins
    sign_in_as create_reviewer

    visit review_project_path(project, review_kind: "approve")
    total = find(".coin-total")
    assert_no_selector "#coin-breakdown", visible: :visible

    total.hover
    within "#coin-breakdown" do
      assert_text "2.80h × #{ShopItem::COINS_PER_HOUR}"
      assert_text ShopItem.coins_for_hours(2.8).to_s
      assert_text "Devlogs"
      assert_text devlog_coins.to_s
    end
    screenshot "review-page/coin-breakdown"

    fill_in "review_decision[approved_hours]", with: "4"
    total.hover
    within("#coin-breakdown") { assert_text "4.00h × #{ShopItem::COINS_PER_HOUR}" }
    assert_text "4.00h · #{ShopItem.coins_for_hours(4) + devlog_coins} coins"
  end

  test "the coin total counts the exact tracked seconds behind a rounded hours figure" do
    project = create_shipped_project(hackatime_names: %w[thing])
    record_ship_hours(project, seconds: 35_986)
    sign_in_as create_reviewer
    exact = ShopItem.coins_for_hours(35_986 / 3600.0) + project.reload.unpaid_devlog_coins
    assert_not_equal ShopItem.coins_for_hours(10.0), ShopItem.coins_for_hours(35_986 / 3600.0)

    visit review_project_path(project, review_kind: "approve")
    assert_text "10.00h · #{exact} coins"

    fill_in "review_decision[approved_hours]", with: "10.00"
    assert_text "10.00h · #{exact} coins"
  end

  test "tapping the coin total opens the breakdown" do
    project = create_shipped_project(hackatime_names: %w[thing])
    record_ship_hours(project, seconds: 10_080)
    sign_in_as create_reviewer

    visit review_project_path(project, review_kind: "approve")
    find("h1").hover
    execute_script("document.querySelector('.coin-total').focus({ focusVisible: false })")
    assert_selector "#coin-breakdown", visible: :visible, text: "Devlogs"
  end

  test "changed hours survive a refresh, and unchanged hours follow the server" do
    project = create_shipped_project(hackatime_names: %w[thing])
    record_ship_hours(project, seconds: 23_323, ai_seconds: 9_292)
    sign_in_as create_reviewer

    visit review_project_path(project, review_kind: "approve")
    assert_field "review_decision[approved_hours]", with: "4.76"
    fill_in "review_decision[message]", with: "Nice work."
    record_ship_hours(project, seconds: 24_000, ai_seconds: 9_292)
    visit review_project_path(project, review_kind: "approve")
    assert_field "review_decision[message]", with: "Nice work."
    assert_field "review_decision[approved_hours]", with: "4.95"

    fill_in "review_decision[approved_hours]", with: "2.76"
    fill_in "Why hours changed", with: "Mostly AI code"
    uncheck "AI time at a third"
    visit review_project_path(project, review_kind: "approve")

    assert_field "review_decision[approved_hours]", with: "2.76"
    assert_field "Why hours changed", with: "Mostly AI code"
    assert_unchecked_field "AI time at a third"
    assert_text "Was 4.95h"
    assert_text "2.76h ·"
    screenshot "review-page/hours-after-refresh"
  end

  private

  def assert_above_dock(element)
    sleep 0.1
    bottom = evaluate_script("arguments[0].getBoundingClientRect().bottom", element)
    assert_operator bottom, :<=, evaluate_script("document.querySelector('.dock').getBoundingClientRect().top")
    assert_operator bottom, :<=, evaluate_script("document.querySelector('.review-decision').getBoundingClientRect().bottom")
  end

  def assert_in_view(element)
    bottom = evaluate_script("arguments[0].getBoundingClientRect().bottom", element)
    assert_operator bottom, :<=, evaluate_script("window.innerHeight")
  end
end
