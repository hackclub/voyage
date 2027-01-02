# frozen_string_literal: true

require "test_helper"

class TelescreenOpenCaseTest < ActionDispatch::IntegrationTest
  setup do
    @ordinary = create_sent_project("Ordinary", "ts-1")
    @case_open = create_sent_project("Case open", "ts-2")
    sign_in_as create_reviewer
  end

  # Ways the sweep could fail: it stops at the first page; a failed request puts every hidden ship back;
  # a ship whose case closed stays hidden; the owner sees a queue position that reviewers don't.
  test "a ship leaves the review queue while its fraud case is open and returns once the case closes" do
    sweep([ "unknown" ], [ "ts-2" ], [])

    assert_queue "Ordinary"
    assert_nil @case_open.reload.review_queue_position
    assert @case_open.submitted?
    save_queue

    stub_page(0, nil, status: 503)
    assert_raises(Fraud::Client::Error) { with_fraud { FraudCaseSweepJob.perform_now } }
    assert_queue "Ordinary"

    sweep([])
    assert_queue "Ordinary", "Case open"
  end

  test "an approved outcome puts the ship back without waiting for the next sweep" do
    sweep([ "ts-2" ], [])
    assert_queue "Ordinary"

    post fraud_webhook_path, params: { event: "outcome.set", projectId: "ts-2",
                                       outcome: { status: "approved", result: "pass",
                                                  reviewedAt: Time.current.iso8601 } }, as: :json

    assert_response :success
    assert_queue "Ordinary", "Case open"
  end

  test "a reship isn't hidden by the earlier ship's case" do
    sweep([ "ts-2" ], [])
    @case_open.reload.reject!(reviewer: create_reviewer, reason: "The demo link is broken.")
    assert @case_open.reload.ship!(actor: @case_open.user)

    assert_queue "Ordinary", "Case open"
  end

  private

  def create_sent_project(title, fraud_id)
    create_shipped_project(title: title, repo_url: "https://example.com/#{fraud_id}").tap do |project|
      project.update_columns(fraud_project_id: fraud_id, integrity_status: Project.integrity_statuses[:pending])
    end
  end

  # Each argument is one page of Telescreen's list, with one project to a page.
  def sweep(*pages)
    pages.each_with_index { |ids, offset| stub_page(offset, ids) }
    with_fraud { stub_const(Fraud::Client, :MAX_PAGE_SIZE, 1) { FraudCaseSweepJob.perform_now } }
  end

  def stub_page(offset, ids, status: 200)
    stub_request(:get, fraud_projects_url)
      .with(query: hash_including(state: "pending_rejection", offset: offset.to_s),
            headers: { "Authorization" => "Bearer ysws_test" })
      .to_return(status: status, body: { projects: ids&.map { |id| { id: id } } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end

  def assert_queue(*titles)
    get review_root_path
    assert_response :success
    [ "Ordinary", "Case open" ].each do |title|
      assert_select "h3", text: title, count: titles.include?(title) ? 1 : 0
    end
  end

  def save_queue
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/review_queue_open_fraud_case.html"), response.body)
  end
end
