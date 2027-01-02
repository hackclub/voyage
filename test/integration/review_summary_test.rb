# frozen_string_literal: true

require "test_helper"

class ReviewSummaryTest < ActionDispatch::IntegrationTest
  setup do
    @project = create_shipped_project(hackatime_names: %w[alpha])
    sign_in_as create_reviewer
  end

  def facts = ".review-card .review-summary__facts"

  def introspect_params
    link = css_select(".review-card .plate__head a").find { |a| a.text.strip == "Introspect ↗" }
    uri = URI.parse(link["href"])
    assert_equal "introspect.sahil.ink", uri.host
    URI.decode_www_form(uri.query).group_by(&:first).transform_values { |pairs| pairs.map(&:last) }
  end

  def save_body(name)
    path = Rails.root.join("tmp/screenshots/review-page/#{name}.html")
    FileUtils.mkdir_p(path.dirname)
    File.write(path, response.body)
  end

  test "the submission card holds the hours, checks and fraud facts with their actions" do
    @project.current_ship_snapshot.record_fetch!([
      { "name" => "alpha", "seconds" => 9 * 3600, "ai_seconds" => 3 * 3600 },
      { "name" => "beta", "seconds" => 3 * 3600, "ai_seconds" => 0 }
    ])
    record_check_run(@project, results: [
      ProjectChecks::Result.failure(:demo_reachable, :hard, "The demo link answered 404 Not Found.")
    ]).update!(ship_snapshot: @project.current_ship_snapshot)
    @project.update_columns(submitted_elsewhere: true, elsewhere_programs: "Highway",
                            tutorial_links: [ "https://youtube.com/watch?v=abc" ],
                            fraud_project_id: "joe-1")

    get review_project_path(@project)
    save_body("summary-facts")

    assert_select "h2", text: "Hours and checks", count: 0
    assert_select ".review-card .plate__head details", count: 0
    assert_select ".review-card .plate__head a[href$='/projects/joe-1'][target=_blank]", text: "Telescreen ↗"
    assert_select facts do
      assert_select "dd > span > button.chip", text: "12.0h"
      assert_select "#review-tracked-projects li", count: 2
      assert_select "#review-tracked-projects li:nth-child(1)", text: /\A\s*alpha\s+9\.0h\s*\z/
      assert_select "#review-tracked-projects li:nth-child(2)", text: /\A\s*beta\s+3\.0h\s*\z/
      assert_select "dd", text: "3.0h AI-assisted"
      assert_select "dd .chip--red", text: "1 check failed"
      assert_select "form[action='#{review_project_checks_path(@project)}'][method=post] " \
                    "button[aria-label='Run checks again']"
      assert_select "a[aria-label='Open fraud review'][target=_blank][href$='/projects/joe-1']"
      assert_select "dd", text: "Highway"
      assert_select "dd a[href='https://youtube.com/watch?v=abc']"
    end
    assert_select "#checks-dialog a[href='#{review_project_checks_path(@project)}']", text: "Overrides"

    get review_project_checks_path(@project)
    assert_select "a", text: "Overrides", count: 0
  end

  test "Tracked says when no Hackatime project is linked or the hours were never fetched" do
    get review_project_path(@project)
    assert_select "#{facts} dd button.chip--red", text: "Not fetched"
    assert_select "#{facts} dt", text: "AI time", count: 0
    assert_select "#review-tracked-projects li", text: "alpha"
    assert_select ".review-card .plate__head", text: /Telescreen/, count: 0

    @project.current_ship_snapshot.update!(links: [])
    get review_project_path(@project)
    assert_select "#{facts} dd .text-red-700", text: "No Hackatime project linked"
  end

  test "Introspect opens with this ship's links, hours and Hackatime projects, for GitHub repositories only" do
    @project.user.update_columns(slack_id: "U0MAKER")
    @project.update_columns(repo_url: "github.com/maker/a-thing/tree/main/src", demo_url: "javascript:alert(1)")
    get review_project_path(@project)
    assert_equal({ "repo_url" => [ "https://github.com/maker/a-thing" ], "slack_id" => [ "U0MAKER" ],
                   "hackatime_projects" => [ "alpha" ] }, introspect_params)

    @project.update_columns(demo_url: "https://a-thing.example/?a=1&b=2")
    @project.current_ship_snapshot.record_fetch!([ { "name" => "alpha, beta", "seconds" => 9 * 3600 },
                                                   { "name" => "gamma", "seconds" => 1800 } ])
    get review_project_path(@project)
    save_body("summary-introspect")
    assert_equal [ "https://a-thing.example/?a=1&b=2" ], introspect_params["demo_url"]
    assert_equal [ "9.5" ], introspect_params["hours"]
    assert_equal [ "alpha, beta", "gamma" ], introspect_params["hackatime_projects"]

    @project.update_columns(repo_url: "https://gitlab.com/maker/a-thing")
    get review_project_path(@project)
    assert_select "a", text: "Introspect ↗", count: 0
  end

  test "an approved project shows the coins its last approval paid" do
    record_ship_hours(@project, seconds: 2 * 3600)
    post review_project_decision_path(@project), params: {
      review_decision: { verdict: "approve", message: "Approved.", justification: "Commits check out.",
                         technical_features: "A parser." }
    }
    assert @project.reload.approved?

    get review_project_path(@project)
    assert_select "#{facts} dd", text: /\A\d+ coins from the last approval\z/
  end

  test "the submitter line counts reships alongside first ships" do
    LedgerEntry.where(user: @project.user, kind: %i[shipped reshipped]).delete_all
    LedgerEntry.grant!(user: @project.user, kind: :shipped, source: @project)
    LedgerEntry.grant!(user: @project.user, kind: :reshipped, source: @project, once: false)

    get review_project_path(@project)
    assert_select ".review-summary__about p", text: /2 ships/
  end
end
