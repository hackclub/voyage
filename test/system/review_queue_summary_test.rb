# frozen_string_literal: true

require "application_system_test_case"

class ReviewQueueSummarySystemTest < ApplicationSystemTestCase
  test "the queue figures show above the submissions and the longest wait opens its project" do
    create_shipped_project(title: "Greenpath Radio").update_column(:shipped_at, 5.days.ago)
    create_shipped_project(title: "Crystal Lamp").update_column(:shipped_at, 3.hours.ago)
    sign_in_as create_reviewer(name: "Hornet")

    visit review_root_path
    assert_selector "[data-figure=over-target]", text: "1"
    screenshot "review_queue_summary"

    page.current_window.resize_to(390, 844)
    screenshot "review_queue_summary_mobile"

    find("[data-figure=longest-wait] a").click
    assert_selector "h1", text: "Greenpath Radio"
  end
end
