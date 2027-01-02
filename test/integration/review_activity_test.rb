# frozen_string_literal: true

require "test_helper"

class ReviewActivityTest < ActionDispatch::IntegrationTest
  START = Time.utc(2026, 12, 1, 12)
  JSON_TYPE = { "Content-Type" => "application/json" }.freeze

  setup do
    @maker = connected_user(username: "bramric", hackatime_user_id: "4821")
    @maker.update_columns(time_zone: "Asia/Kathmandu")
    @project = create_shipped_project(user: @maker, hackatime_names: [ "alpha, beta", "gamma" ])
    @snapshot = @project.current_ship_snapshot
    @snapshot.update!(window_start_at: START, window_end_at: START + 4.days)
    sign_in_as create_reviewer

    github = Rails.application.config.github
    @github_token, github.token = github.token, "test-token"
    stub_spans("alpha, beta" => [ [ 0, 2.hours ] ], "gamma" => [ [ 1.hour, 5.hours ], [ 26.hours, 26.5.hours ] ])
    stub_commits([ commit("c" * 40, 25.hours, message: "Merge branch 'radio'", parents: 2),
                   commit("b" * 40, 5.hours, message: "Add the <b>tuner</b>", additions: 1200, deletions: 3),
                   commit("a" * 40, 30.minutes) ])
  end

  teardown { Rails.application.config.github.token = @github_token }

  def stub_spans(by_project)
    by_project.each do |name, spans|
      rows = spans.map { |from, to| { start_time: (START + from).to_f, end_time: (START + to).to_f, duration: to - from } }
      stub_request(:get, spans_url).with(query: hash_including("project" => name, "start_date" => START.iso8601))
        .to_return(status: 200, body: { spans: rows }.to_json, headers: JSON_TYPE)
    end
  end

  def spans_url = hackatime_url("/api/v1/users/4821/heartbeats/spans")

  def commit(sha, after, message: "Start", additions: 10, deletions: 2, parents: 1)
    { oid: sha, url: "https://github.com/maker/a-thing/commit/#{sha}", messageHeadline: message,
      authoredDate: (START + after).iso8601, additions: additions, deletions: deletions,
      parents: { totalCount: parents }, author: { name: "Bramric", user: { login: "bramric" } } }
  end

  def history(nodes, after: nil)
    { data: { repository: { isPrivate: false, defaultBranchRef: { target: { history: {
      pageInfo: { hasNextPage: after.present?, endCursor: after }, nodes: nodes
    } } } } } }
  end

  def stub_commits(nodes) = stub_graphql(history(nodes))

  def stub_graphql(*bodies, status: 200)
    stub_request(:post, github_url("/graphql"))
      .to_return(*bodies.map { |body| { status: status, body: body.to_json, headers: JSON_TYPE } })
  end

  def open_activity(save: nil)
    get review_project_activity_path(@project)
    assert_response :success
    assert_select "turbo-frame#review_activity"
    return unless save

    path = Rails.root.join("tmp/screenshots/review-page/#{save}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end

  def commit_times
    css_select("#review-commits li").to_h { |row| [ row["data-commit"], row.at_css(".tally").text.strip ] }
  end

  test "each commit has the time since the previous one, without merges, and time both projects tracked counts once" do
    open_activity(save: "activity")

    assert_equal({ "rest" => "30m", "bbbbbbb" => "4h 30m", "aaaaaaa" => "30m" }, commit_times)
    assert_select "#review-commits h3", text: "2 commits since 1 Dec 2026"
    assert_select "[data-commit=bbbbbbb]" do
      assert_select ".text-gold-700", text: "4h 30m"
      assert_select "a[href='https://github.com/maker/a-thing/commit/#{"b" * 40}']"
      assert_select "p", text: /Add the <b>tuner<\/b>/
      assert_select "span", text: "+1,200"
      assert_select "p", text: /bramric · 1 Dec 22:45/
    end
    assert_select "[data-commit=aaaaaaa] .text-gold-700", count: 0
  end

  def cell_titles
    css_select("#review-heatmap [title]").map { |cell| cell["title"] }.reject { |title| title.end_with?(": 0m") }
  end

  test "the heatmap puts tracked time in the member's time zone" do
    open_activity
    # 12:00 to 17:00 UTC, then 14:00 to 14:30 the next day, at UTC+5:45.
    assert_equal [ "Tue 1 Dec, 15:00–18:00: 15m", "Tue 1 Dec, 18:00–21:00: 3h", "Wed 2 Dec, 18:00–21:00: 30m",
                   "Tue 1 Dec, 21:00–24:00: 1h 45m" ], cell_titles
    assert_select "#review-heatmap [title]", count: 16
    assert_select "p", text: "Times are in Asia/Kathmandu."
  end

  test "the heatmap counts both hours when the clocks go back" do
    @maker.update_columns(time_zone: "America/New_York")
    @snapshot.update!(window_start_at: Time.utc(2026, 11, 1, 4), window_end_at: Time.utc(2026, 11, 2))
    rows = [ { start_time: Time.utc(2026, 11, 1, 4).to_f, end_time: Time.utc(2026, 11, 1, 8).to_f } ]
    stub_request(:get, spans_url).with(query: hash_including({}))
      .to_return(status: 200, body: { spans: rows }.to_json, headers: JSON_TYPE)
    open_activity
    assert_equal [ "Sun 1 Nov, 00:00–03:00: 4h" ], cell_titles
  end

  test "a ship with no tracked time says so instead of drawing a heatmap" do
    stub_spans("alpha, beta" => [], "gamma" => [])
    open_activity
    assert_select "p", text: "Hackatime has no tracked time for this ship."
    assert_select "#review-heatmap", count: 0
    assert_equal "0m", commit_times["aaaaaaa"]
  end

  test "only the ship's window and the linked folder are asked for" do
    @project.update_columns(repo_url: "https://github.com/maker/a-thing/tree/main/firmware")
    open_activity
    assert_requested(:post, github_url("/graphql")) do |request|
      JSON.parse(request.body)["variables"] == { "owner" => "maker", "name" => "a-thing", "path" => "firmware",
                                                 "since" => "2026-12-01T12:00:00Z", "until" => "2026-12-05T12:00:00Z" }
    end
  end

  test "a long history lists the newest commits and doesn't guess the time of the oldest one" do
    pages = 3.times.map do |page|
      nodes = 100.times.map { |i| commit(format("%07d", (page * 100) + i).ljust(40, "0"), 300.minutes - ((page * 100) + i).minutes) }
      history(nodes, after: "cursor-#{page}")
    end
    stub_graphql(*pages)
    open_activity

    assert_requested :post, github_url("/graphql"), times: 3
    assert_select "#review-commits h3", text: "Newest 299 commits"
    assert_equal "1m", commit_times["0000298"]
  end

  test "commits still show when Hackatime refuses the member, who stays connected" do
    stub_request(:get, spans_url).with(query: hash_including({})).to_return(status: 401, body: "{}", headers: JSON_TYPE)
    open_activity
    assert_select "p", text: /Hackatime refused the member's connection/
    assert_select "#review-commits li", count: 2
    assert_select "#review-commits .w-16", count: 0
    assert @maker.reload.hackatime_connected?

    stub_request(:get, spans_url).with(query: hash_including({})).to_return(status: 502, body: "down")
    open_activity
    assert_select "p", text: /Couldn't reach Hackatime/

    @maker.disconnect_hackatime!
    open_activity
    assert_select "p", text: /Hackatime account isn't connected/

    @snapshot.update!(links: [])
    open_activity
    assert_select "p", text: "No Hackatime projects are linked."
  end

  test "each way the commits can be missing says so" do
    missing = { data: { repository: nil }, errors: [ { type: "NOT_FOUND", message: "Could not resolve" } ] }
    private_repo = history([ commit("a" * 40, 1.hour) ])
    private_repo[:data][:repository][:isPrivate] = true
    [ missing, private_repo ].each do |body|
      stub_graphql(body)
      open_activity
      assert_select "#review-commits", text: /GitHub can't find this repository/
    end

    stub_graphql({ data: nil, errors: [ { type: "RATE_LIMITED", message: "API rate limit exceeded" } ] })
    open_activity
    assert_select "#review-commits", text: /Couldn't load commits from GitHub/

    stub_graphql({ message: "Bad credentials" }, status: 401)
    open_activity
    assert_select "#review-commits", text: /Couldn't load commits from GitHub/

    stub_graphql({ data: { repository: { isPrivate: false, defaultBranchRef: nil } } })
    open_activity
    assert_select "#review-commits", text: /no commits on the default branch/

    @project.update_columns(repo_url: "https://gitlab.com/maker/a-thing")
    open_activity
    assert_select "#review-commits", text: /isn't on GitHub/

    Rails.application.config.github.token = nil
    @project.update_columns(repo_url: "https://github.com/maker/a-thing")
    open_activity
    assert_select "#review-commits", text: /Couldn't load commits from GitHub/
  end

  test "a ship without recorded hours says so, and participants can't open the tab" do
    @project.ship_snapshots.delete_all
    open_activity
    assert_select "turbo-frame", text: /No hours were recorded for this ship/

    sign_in_as @maker
    get review_project_activity_path(@project)
    assert_not_equal 200, response.status
  end
end
