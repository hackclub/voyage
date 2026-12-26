# frozen_string_literal: true

require "application_system_test_case"

class FeedScrollTest < ApplicationSystemTestCase
  setup do
    @viewer = create_user(username: "cornifer")
    @logs = 25.times.map do |i|
      project = create_project(user: create_user(username: "maker#{i}"), title: "Project #{i}")
      devlog = create_devlog(project, body: "Devlog number #{i}: wired the ledger up and fixed the streak count.")
      devlog.update_columns(created_at: (i + 1).minutes.ago)
      devlog
    end
    sign_in_as(@viewer)
    page.execute_script("localStorage.setItem('keep:transitions', 'off')")
  end

  test "scrolling to the bottom loads the next devlogs, and liking one keeps the scroll" do
    visit feed_path
    assert_selector ".feed-card", count: 20

    # The masonry grid keeps growing the page as cards pack, so one early scroll can stop short of the frame.
    eventually { scroll_to(:bottom) && page.has_selector?(".feed-card", count: 25, wait: 0.5) }
    assert_selector ".feed-card", count: 25
    assert_selector ".feed-end"

    last = @logs.last
    within("##{dom_id(last, :feed)}") { click_on "Like" }
    within("##{dom_id(last, :feed)}") do
      assert_selector "button[aria-pressed=true]", text: "Like"
      assert_selector ".reactions__total", text: "1"
    end
    assert_selector ".feed-card", count: 25

    screenshot("feed-scrolled")
  end
end
