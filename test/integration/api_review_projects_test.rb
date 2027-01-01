# frozen_string_literal: true

require "test_helper"

class ApiReviewProjectsTest < ActionDispatch::IntegrationTest
  setup do
    @reviewer = create_reviewer
    @key = @reviewer.regenerate_api_key!
    @maker = create_user(username: "maker", name: "Realfirst Reallast", email: "private@example.com",
                         verification_status: "verified")
    @project = queued("Weather station", user: @maker, shipped: 3.days.ago)
  end

  def auth(key = @key) = { "Authorization" => "Bearer #{key}" }

  def queue(**params)
    get "/api/v1/review/projects", params: params, headers: auth
    assert_response :success
    response.parsed_body
  end

  def queue_titles(body = queue) = (body.fetch("yours") + body.fetch("projects")).map { it.fetch("title") }

  def paths = [ "/api/v1/review/projects", "/api/v1/review/projects/#{@project.id}" ]

  def queued(title, shipped:, **attrs)
    project = create_shipped_project(title: title, **attrs)
    project.update_column(:shipped_at, shipped)
    project
  end

  test "no key is refused" do
    paths.each do |path|
      get path
      assert_response :unauthorized, path
    end
  end

  test "a key belonging to someone who can't review is forbidden" do
    key = create_user.regenerate_api_key!

    paths.each do |path|
      get path, headers: auth(key)
      assert_response :forbidden, path
      assert_no_match "Weather station", response.body
    end
  end

  test "access ends as soon as the reviewer role is removed" do
    paths.each do |path|
      get path, headers: auth
      assert_response :success, path
    end

    @reviewer.update!(role: :participant)

    paths.each do |path|
      get path, headers: auth
      assert_response :forbidden, path
    end
  end

  test "a suspended reviewer is forbidden" do
    @reviewer.suspend!

    get "/api/v1/review/projects", headers: auth

    assert_response :forbidden
  end

  test "there are no write routes" do
    post "/api/v1/review/projects", headers: auth
    assert_response :not_found
    delete "/api/v1/review/projects/#{@project.id}", headers: auth
    assert_response :not_found
  end

  test "the queue holds what the web queue holds, in the same order" do
    queued("Newer", shipped: 1.day.ago)
    queued("Claimed", shipped: 4.days.ago).claim!(create_reviewer)
    queued("Own", shipped: 5.days.ago, user: @reviewer)
    queued("Flagged away", shipped: 6.days.ago).flag!(actor: create_reviewer, body: "Looks copied.")
    queued("Suspended maker", shipped: 7.days.ago).user.suspend!
    queued("Tagged", shipped: 2.days.ago).retag!(actor: nil, reviewers: [ @reviewer ])
    create_project(title: "Draft")

    sign_in_as @reviewer
    get review_root_path(view: "list")
    web = css_select("[data-list=waiting] tbody td.table__primary a.link").map { it.text.strip }

    assert_equal web, queue_titles
    assert_equal [ "Tagged", "Own", "Weather station", "Newer", "Claimed" ], web.first(5)
    assert_equal [ "Tagged" ], queue.fetch("yours").map { it.fetch("title") }
  end

  test "the queue takes the web's sort and filter options but not search" do
    queued("Board", shipped: 1.day.ago, project_type: :hardware, platforms: [])

    assert_equal [ "Board", "Weather station" ], queue_titles(queue(sort: "newest"))
    assert_equal [ "Board" ], queue_titles(queue(type: "hardware"))
    assert_equal [ "Weather station", "Board" ], queue_titles(queue(q: "Reallast"))
  end

  test "the queue is paginated" do
    Paged::DEFAULT_PER.times { queued("Filler #{it}", shipped: 1.hour.ago) }

    first = queue
    second = queue(page: 2)

    assert_equal [ 1, 2, Paged::DEFAULT_PER + 1 ], first.values_at("page", "pages", "total")
    assert_equal Paged::DEFAULT_PER, first.fetch("projects").size
    assert_equal 1, second.fetch("projects").size
  end

  test "a submission includes hours, devlogs, check results and past decisions" do
    reviewer = create_reviewer(username: "checker")
    project = create_shipped_project(user: @maker, title: "Radio")
    project.reject!(reviewer: reviewer, reason: "The README is empty.")
    create_devlog(project.reload, body: "Soldered the antenna and measured the signal for an hour.")
    project.ship!(actor: @maker)
    record_ship_hours(project.reload, seconds: 7200)
    result = ProjectChecks::Result.new(key: "readme_present", severity: "hard", status: "pass",
                                       message: "Found it.", evidence: [ "300 words" ])
    withheld = %w[duplicate_repo shipped_elsewhere approved_elsewhere_since_start].map { result.with(key: it) }
    record_check_run(project, results: [ result, *withheld ]).update!(ship_snapshot: project.current_ship_snapshot)

    get "/api/v1/review/projects/#{project.id}", headers: auth

    assert_response :success
    body = response.parsed_body.fetch("project")
    assert_equal "Radio", body["title"]
    assert_equal "software", body["project_type"]
    assert_equal project.repo_url, body["repo_url"]
    assert_equal "maker", body["author"]
    assert_equal 2.0, body.dig("hours", "tracked")
    assert_match "Soldered the antenna", body.dig("devlogs", 0, "body")
    assert_equal [ "readme_present" ], body.dig("checks", "results").map { it["key"] }
    past = body.fetch("past_reviews")
    assert_equal [ "rejected" ], past.map { it["verdict"] }
    assert_equal "checker", past.first["reviewer"]
    assert_equal "The README is empty.", past.first["message"]

    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/api_review_project.json"), JSON.pretty_generate(response.parsed_body))
  end

  test "email addresses in check evidence are redacted" do
    result = ProjectChecks::Result.new(key: "web_commits", severity: "soft", status: "fail",
                                       message: "Web commits.", evidence: [ "Add files (by someone@example.org)" ])
    record_check_run(@project, results: [ result ]).update!(ship_snapshot: @project.current_ship_snapshot)

    get "/api/v1/review/projects/#{@project.id}", headers: auth

    assert_equal [ "Add files (by [email])" ], response.parsed_body.dig("project", "checks", "results", 0, "evidence")
  end

  test "settings links reviewers, and nobody else, to the MCP setup guide" do
    guide = "a[href='https://github.com/hackclub/voyage/blob/main/mcp/README.md']"

    sign_in_as create_user
    get settings_path
    assert_select guide, count: 0

    sign_in_as @reviewer
    get settings_path
    assert_select guide, text: /setup guide/i
    File.write(Rails.root.join("tmp/screenshots/reviewer_settings.html"), response.body)
  end

  test "drafts and unknown ids are not found" do
    [ create_project.id, 0 ].each do |id|
      get "/api/v1/review/projects/#{id}", headers: auth
      assert_response :not_found
    end
  end

  test "private, fraud and flag data are absent" do
    @project.retag!(actor: nil, reviewers: [ @reviewer ])
    @project.flag!(actor: create_reviewer, body: "Secret concern")
    @project.update_columns(integrity_reason: "Secret integrity", fraud_project_id: "fraud-123")
    nameless = queued("Nameless", shipped: 1.day.ago, user: create_user(name: "Hidden Person"))

    bodies = [ *paths, "/api/v1/review/projects/#{nameless.id}" ].map do |path|
      get path, headers: auth
      assert_response :success
      response.body
    end.join

    [ "private@example.com", "Realfirst", "Reallast", "Hidden Person", "Secret", "fraud", "flag",
      "integrity", "verification", "verified", "email", "address", "hca_id", "slack" ].each do |term|
      assert_no_match(/#{Regexp.escape(term)}/i, bodies, term)
    end
  end

  test "a GET changes nothing" do
    create_devlog(@project)
    paths.each { get it, headers: auth } # settles the lazily created settings row
    before = table_rows

    assert_no_enqueued_jobs do
      paths.each do |path|
        get path, headers: auth
        assert_response :success
      end
    end

    assert_equal before, table_rows
    assert_nil @project.reload.claimed_by_id
  end

  private

  def table_rows
    connection = ActiveRecord::Base.connection
    (connection.tables - %w[schema_migrations ar_internal_metadata]).sort.index_with do |table|
      connection.select_rows("SELECT row_to_json(t)::text FROM #{connection.quote_table_name(table)} t ORDER BY 1")
    end
  end
end
