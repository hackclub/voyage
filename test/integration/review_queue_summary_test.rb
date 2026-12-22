# frozen_string_literal: true

require "test_helper"

class ReviewQueueSummaryTest < ActionDispatch::IntegrationTest
  setup do
    @me = create_reviewer(name: "Hornet")
    sign_in_as @me
  end

  test "the queue shows total hours, the longest wait, the median wait and how many are over target" do
    oldest = queued("Oldest", hours: 1.5, shipped: 5.days.ago)
    claimed = queued("Claimed by me", hours: 2, shipped: 4.days.ago)
    claimed.claim!(@me)
    queued("Hardware", hours: 4, shipped: 1.hour.ago, project_type: :hardware, platforms: [])
    flagged = queued("Flagged", hours: 50, shipped: 9.days.ago)
    flagged.update_column(:flagged_at, Time.current)
    decided = queued("Decided", hours: 70, shipped: 20.days.ago)
    decided.reject!(reviewer: create_reviewer(name: "Quirrel"), reason: "Dead demo.")
    decided.ship_snapshots.last.update_columns(created_at: 40.hours.ago, decided_at: 10.hours.ago)

    get review_root_path

    assert_figure "hours", "7.5h"
    assert_figure "longest-wait", "5 days"
    assert_select "[data-figure=longest-wait] a[href=?]", review_project_path(oldest)
    assert_figure "median-wait", "30h"
    assert_figure "over-target", "2"
    File.write(Rails.root.join("tmp/screenshots/review_queue_summary.html").tap { it.dirname.mkpath }, response.body)

    get review_root_path(type: "hardware")
    assert_figure "hours", "4.0h"
    assert_figure "over-target", "0"
  end

  test "a flagged project handed to this reviewer counts, as it does in the waiting count" do
    flagged = queued("Handed over", hours: 3, shipped: 2.days.ago)
    flagged.update_column(:flagged_at, 1.hour.ago)
    flagged.assignments.create!(reviewer: @me)

    get review_root_path

    assert_select ".stat-filter.is-current strong", text: "1"
    assert_figure "hours", "3.0h"
  end

  test "an empty queue shows zero hours and no wait, and other lists have no figures" do
    get review_root_path
    assert_figure "hours", "0.0h"
    assert_figure "longest-wait", "—"
    assert_figure "median-wait", "—"

    get review_root_path(list: "approved")
    assert_select "[data-figure]", count: 0
  end

  private

  def queued(title, hours:, shipped:, **attrs)
    project = create_shipped_project(title: title, **attrs)
    project.hackatime_links.update_all(counted_seconds: 0)
    project.hackatime_links.create!(hackatime_project_name: title.parameterize, counted_seconds: (hours * 3600).to_i)
    project.update_column(:shipped_at, shipped)
    project
  end

  def assert_figure(name, text)
    assert_equal text, css_select("[data-figure=#{name}] dd").text.strip
  end
end
