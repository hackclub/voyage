# frozen_string_literal: true

require "application_system_test_case"

class ReviewActivitySystemTest < ApplicationSystemTestCase
  JSON_TYPE = { "Content-Type" => "application/json" }.freeze

  setup do
    @start = Time.utc(2026, 10, 20)
    maker = connected_user(username: "bramric", hackatime_user_id: "4821")
    maker.update_columns(time_zone: "Australia/Sydney")
    @project = create_shipped_project(title: "Greenpath Radio", user: maker, hackatime_names: %w[radio])
    record_ship_hours(@project, seconds: 40 * 3600, lapse_seconds: 7 * 3600)
    github = Rails.application.config.github
    @github_token, github.token = github.token, "test-token"
    sign_in_as create_reviewer(name: "Hornet")
  end

  teardown { Rails.application.config.github.token = @github_token }

  def stub_activity(days)
    @project.current_ship_snapshot.update!(window_start_at: @start, window_end_at: @start + days.days)
    spans = days.times.reject { |day| day % 4 == 3 }.map do |day|
      from = @start + day.days + (day % 5 * 3).hours
      { start_time: from.to_f, end_time: (from + (20 + (day * 37 % 200)).minutes).to_f }
    end
    stub_request(:get, hackatime_url("/api/v1/users/4821/heartbeats/spans")).with(query: hash_including({}))
      .to_return(status: 200, body: { spans: spans }.to_json, headers: JSON_TYPE)

    messages = [ "Start the radio case", "Add the tuner dial and its detents, and move the antenna to the back " * 4, "x" * 200, "Fix a typo" ]
    nodes = days.times.select { |day| day % 3 == 1 }.map do |day|
      sha = format("%07x", day * 99_991).ljust(40, "0")
      { oid: sha, url: "https://github.com/maker/a-thing/commit/#{sha}", messageHeadline: messages[day % 4],
        authoredDate: (@start + day.days + 20.hours).iso8601, additions: day * 131, deletions: day * 7,
        parents: { totalCount: 1 }, author: { name: "Bramric", user: { login: "bramric" } } }
    end
    history = { pageInfo: { hasNextPage: false, endCursor: nil }, nodes: nodes }
    stub_request(:post, github_url("/graphql")).to_return(status: 200, headers: JSON_TYPE, body: {
      data: { repository: { isPrivate: false, defaultBranchRef: { target: { history: history } } } }
    }.to_json)
  end

  def horizontal_overflow = evaluate_script("document.documentElement.scrollWidth - document.documentElement.clientWidth")

  %w[light dark].each do |theme|
    test "the Activity tab shows the heatmap and the commits in the #{theme} theme" do
      stub_activity(16)
      execute_script("document.cookie = 'theme=#{theme}; path=/'")
      visit review_project_path(@project)
      click_on "Activity"
      assert_selector "#review-heatmap"
      assert_selector "#review-commits li", minimum: 5
      assert_equal 0, horizontal_overflow
      execute_script("document.querySelector('.review-reviews').scrollIntoView({ block: 'start' })")
      execute_script("window.scrollBy(0, -100)")
      screenshot "review-page/activity-#{theme}"
    end
  end

  test "a long ship scrolls its heatmap sideways instead of the page, and one day still draws" do
    stub_activity(120)
    visit review_project_path(@project, pane: "activity")
    assert_selector "#review-heatmap"
    assert_equal 0, horizontal_overflow
    assert_operator evaluate_script("(e => e.scrollWidth - e.clientWidth)(document.querySelector('#review-heatmap [role=img]'))"), :>, 0
    page.current_window.resize_to(500, 844)
    assert_equal 0, horizontal_overflow
    execute_script("document.querySelector('#review-heatmap').scrollIntoView({ block: 'start' })")
    execute_script("window.scrollBy(0, -100)")
    screenshot "review-page/activity-narrow"

    stub_activity(1)
    page.current_window.resize_to(1400, 1100)
    visit review_project_path(@project, pane: "activity")
    assert_selector "#review-heatmap [title]", count: 8
    screenshot "review-page/activity-one-day"
  end
end
