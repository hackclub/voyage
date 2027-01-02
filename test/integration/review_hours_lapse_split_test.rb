# frozen_string_literal: true

require "test_helper"

class ReviewHoursLapseSplitTest < ActionDispatch::IntegrationTest
  setup do
    @maker = create_user(username: "bramric", hackatime_user_id: "4821")
    @project = create_shipped_project(user: @maker, hackatime_names: %w[alpha])
    sign_in_as create_reviewer
  end

  def save_artifact(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  test "the hours dialog splits tracked time by whether a timelapse was recording" do
    record_ship_hours(@project, seconds: 10 * 3600, lapse_seconds: 7 * 3600)

    get review_project_path(@project)
    save_artifact("review_hours_lapse_split")

    assert_response :success
    assert_select "#hours-lapse-split", count: 1 do
      assert_select "[data-lapse-split=with]", text: "7.0h"
      assert_select "[data-lapse-split=without]", text: "3.0h"
    end
  end

  test "the submission card shows the Lapse time once hours are fetched" do
    get review_project_path(@project)
    assert_select "#review-lapse-time", count: 0

    record_ship_hours(@project, seconds: 10 * 3600)
    get review_project_path(@project)
    assert_select "#review-lapse-time", text: "None"

    @project.current_ship_snapshot.update!(lapse_seconds: nil)
    get review_project_path(@project)
    assert_select "#review-lapse-time", text: "Not fetched"

    record_ship_hours(@project, seconds: 10 * 3600, lapse_seconds: 7 * 3600)
    get review_project_path(@project)
    save_artifact("review_lapse_time")
    assert_select "#review-lapse-time", text: /\A\s*7\.0h\s+in tracked total/
  end

  test "the split is left out when no timelapse time was tracked" do
    record_ship_hours(@project, seconds: 10 * 3600)

    get review_project_path(@project)

    assert_response :success
    assert_select "#hours-lapse-split", count: 0
  end
end
