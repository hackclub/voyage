# frozen_string_literal: true

require "test_helper"

class ShippedElsewhereTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  REPO = "maker/a-thing"
  README = "# A Thing\n\nIt sorts parcels."

  setup do
    stub_github_repo(REPO, readme: README, paths: %w[README.md src/main.py], id: 100)
    stub_page("https://a-thing.example/")
  end

  test "every spelling of a GitHub repository is looked up as the same repository" do
    stub_ships_lookup("https://github.com/maker/a-thing", [ ship ])

    [ "https://github.com/maker/a-thing", "http://www.github.com/maker/a-thing/", "https://GitHub.com/maker/a-thing.git",
      "https://github.com/maker/a-thing.git/", "https://github.com//maker/a-thing?tab=readme-ov-file#install",
      "https://github.com/maker/a%2Dthing", "https://github.com/maker/a-thing/tree/main",
      "https://github.com/maker/a-thing/releases", "https://api.github.com/repos/maker/a-thing",
      "https://raw.githubusercontent.com/maker/a-thing/main/README.md",
      "https://maker.github.io/a-thing/" ].each do |url|
      stub_page(url) unless url.match?(%r{//(www\.|api\.)?github\.com}i)
      result = check(repo_url: url)
      assert result.failed?, "#{url}: #{result.status} #{result.message}"
      assert_includes result.evidence.join, "Battletown"
    end
  end

  test "an earlier ship under the repository's old name is found and shown to the reviewer" do
    stub_renamed_repo("maker/old-name", id: 100, full_name: REPO)
    stub_ships_list([ ship(id: "rec2", code_url: "github.com/maker/old-name", hours: 4.53) ], github_username: "maker")
    project = project_with(repo_url: "https://github.com/#{REPO}")

    result = check(project: project)
    assert result.failed?
    assert_includes result.evidence.join, "old-name"
    assert_includes result.evidence.join, "4.53"

    sign_in_as create_user(admin: true)
    get review_project_checks_path(project)
    assert_response :success
    assert_select "li", text: /Battletown/
    assert_select "li", text: /didn't say/
    save_artifact("shipped_elsewhere_review")

    project.update_columns(submitted_elsewhere: true, elsewhere_programs: "Battletown")
    get review_project_checks_path(project)
    assert_select "li", text: /didn't say/, count: 0
  end

  test "a link that redirects to a shipped GitHub repository is followed" do
    stub_page("https://short.example/thing", status: 302, headers: { "Location" => "https://github.com/#{REPO}" })
    stub_page("https://github.com/#{REPO}")
    stub_ships_lookup("https://github.com/#{REPO}", [ ship ])

    assert check(repo_url: "https://short.example/thing").failed?
  end

  test "a repository on another host is looked up by its link and by the link it redirects to" do
    stub_page("https://codeberg.org/maker/old", status: 301, headers: { "Location" => "https://codeberg.org/maker/new" })
    stub_page("https://codeberg.org/maker/new")
    stub_ships_lookup("https://codeberg.org/maker/new", [ ship(code_url: "https://codeberg.org/maker/new") ])

    assert check(repo_url: "https://codeberg.org/maker/old").failed?
  end

  test "a repository that moved to another owner is found through the member's Slack ID" do
    stub_renamed_repo("previous/a-thing", id: 100, full_name: REPO)
    stub_ships_list([ ship(code_url: "https://github.com/previous/a-thing") ], slack_id: "U0MAKER")

    assert check(project: project_with(user: create_user(slack_id: "U0MAKER"))).failed?
  end

  test "a ship with only the same demo link is reported as a weaker match" do
    stub_github_repo("maker/other", readme: README, paths: %w[src/main.py], id: 200)
    stub_ships_list([ ship(code_url: "https://github.com/maker/other", demo_url: "http://www.a-thing.example") ],
                    github_username: "maker")

    result = check
    assert result.failed?
    assert_match(/same demo link/i, result.message)
  end

  test "Voyage's own ships and unrelated ships don't count" do
    stub_github_repo("maker/other", readme: README, paths: %w[src/main.py], id: 200)
    stub_ships_lookup("https://github.com/#{REPO}", [ ship(program: { id: "voyage", name: "Voyage" }) ])
    stub_ships_list([ ship(code_url: "https://github.com/maker/other", demo_url: nil),
                      ship(id: "rec9", code_url: nil, demo_url: nil) ], github_username: "maker")

    result = check
    assert result.passed?, result.message
    assert_match(/approved/, result.message)
  end

  test "a ship with missing details is still reported" do
    stub_ships_lookup("https://github.com/#{REPO}", [ ship(program: nil, hours: nil, approved_at: nil, demo_url: nil) ])

    assert check.failed?
  end

  test "a failed request is an error unless a match was already found" do
    stub_request(:get, ships_url("/ships")).with(query: hash_including({})).to_return(status: 429)
    result = check
    assert result.errored?, result.status

    stub_ships_lookup("https://github.com/#{REPO}", [ ship ])
    result = check
    assert result.failed?
    assert_match(/couldn't/i, result.message)
  end

  test "a failed GitHub request for an earlier ship is an error, not a pass" do
    stub_ships_list([ ship(code_url: "https://github.com/maker/old-name", demo_url: nil) ], github_username: "maker")
    stub_github_json("/repos/maker/old-name", {}, status: 500)

    assert check.errored?
  end

  test "a long list is cut off and the result says so" do
    ships = 30.times.map { |i| ship(id: "rec#{i}", code_url: "https://github.com/maker/p#{i}", demo_url: nil) }
    ships.each_index { |i| stub_github_json("/repos/maker/p#{i}", { "message" => "Not Found" }, status: 404) }
    stub_ships_list(ships, github_username: "maker")

    result = check
    assert result.passed?, result.message
    assert_match(/15 of this member's 30/, result.message)
  end

  private

  def project_with(repo_url: "https://github.com/#{REPO}", user: create_user)
    create_project(user: user, checks_passed: false, repo_url: repo_url, demo_url: "https://a-thing.example/")
  end

  def check(project: nil, repo_url: "https://github.com/#{REPO}")
    project ||= project_with(repo_url: repo_url)
    run = ProjectCheckRun.start!(project)
    perform_project_checks
    run.reload.result_list.find { |result| result.key == "shipped_elsewhere" }
  end

  def ship(id: "rec1", code_url: "https://github.com/#{REPO}", program: { id: "battletown", name: "Battletown" }, **attrs)
    { id: id, name: "a-thing", program: program, code_url: code_url,
      canonical_code_url: code_url&.sub(%r{\Ahttps?://}, "")&.downcase, demo_url: "https://maker.example/demo",
      hours: 3.5, approved_at: "2026-12-20T00:00:00Z" }.merge(attrs)
  end

  def stub_renamed_repo(old, id:, full_name:)
    stub_github_json("/repos/#{old}", { "message" => "Moved Permanently" }, status: 301,
                     headers: { "Location" => github_url("/repositories/#{id}") })
    stub_github_json("/repositories/#{id}", { "id" => id, "full_name" => full_name, "default_branch" => "main" })
  end

  def save_artifact(name)
    path = Rails.root.join("tmp/screenshots/#{name}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end
end
