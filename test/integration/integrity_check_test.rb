# frozen_string_literal: true

require "test_helper"

class IntegrityCheckTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  def messages_from
    already = enqueued_jobs.size
    yield
    enqueued_jobs.drop(already)
                 .select { |job| job["job_class"] == "SlackDmJob" }
                 .map { |job| job["arguments"].first.symbolize_keys }
  end

  setup do
    @project = create_shipped_project(repo_url: "https://example.com/repo")
    @project.update_columns(fraud_project_id: "joe-1", integrity_status: Project.integrity_statuses[:pending])
    @user = @project.user
  end

  def approve!(project = @project)
    reviewer = create_user(admin: true)
    record_ship_hours(project, seconds: 4 * 3600)
    project.approve!(reviewer: reviewer, message: "Good.", justification: nil,
                     hours: project.next_hour_review(reviewer: reviewer))
  end

  def paid?(project = @project)
    LedgerEntry.exists?(user: project.user, kind: :approved, source: project)
  end

  def post_outcome(status: "approved", token: nil, header: nil, **extra)
    post fraud_webhook_path(token),
         params: { event: "outcome.set", projectId: "joe-1",
                   outcome: { status: status, trustScore: 88,
                              reason: "Looks fine.", reviewedAt: "2026-08-19T10:00:00Z" }.merge(extra) },
         headers: header ? { "X-Webhook-Token" => header } : {},
         as: :json
  end

  test "an approval pays nothing while the integrity check is pending" do
    approve!

    assert @project.reload.approved?
    assert_not paid?
    assert_nil @project.released_at
  end

  test "the webhook releases the reward once a verdict is already in" do
    approve!

    sent = messages_from { post_outcome }.select { |m| m[:category] == "verdict" }

    assert_equal 1, sent.size
    assert_match(/through both stages/, sent.sole[:text])
    assert_response :success
    assert @project.reload.integrity_passed?
    assert_equal 88, @project.integrity_trust_score
    assert @project.released_at
    assert paid?
  end

  test "a verdict after the check releases the reward without a second message" do
    post_outcome

    assert @project.reload.integrity_passed?
    assert_not paid?

    sent = messages_from { approve! }.select { |m| m[:category] == "verdict" }

    assert_equal 1, sent.size

    assert @project.reload.released_at
    assert paid?
  end

  test "a passed check on its own says so and pays nothing" do
    sent = messages_from { post_outcome }.sole

    assert_not paid?
    assert_match(/passed the integrity check/, sent[:text])
  end

  test "an outcome with a status this app doesn't know changes nothing" do
    post_outcome(status: "needs_review")
    assert_response :ok
    assert @project.reload.integrity_pending?

    post fraud_webhook_path, params: { event: "outcome.set", projectId: "joe-1" }, as: :json
    assert @project.reload.integrity_pending?
  end

  test "a failed check on a draft flags it for an admin" do
    @project.update_columns(status: Project.statuses[:draft])
    post_outcome(status: "rejected")

    @project.reload
    assert @project.integrity_failed?
    assert @project.flagged?
    assert_not @project.permanently_rejected?
    assert_match(/integrity check did not pass/, @project.events.last.body)
  end

  test "the same outcome twice pays once" do
    approve!
    post_outcome
    post_outcome

    assert_equal 1, LedgerEntry.where(user: @user, kind: :approved, source: @project).count
  end

  test "an outcome for a project nobody has heard of is accepted and ignored" do
    post fraud_webhook_path, params: { event: "outcome.set", projectId: "nope",
                                       outcome: { status: "approved" } }, as: :json

    assert_response :success
  end

  test "the webhook refuses a request without the token" do
    with_fraud(webhook_token: "s3cret") do
      post_outcome

      assert_response :unauthorized
      assert @project.reload.integrity_pending?
    end
  end

  test "the webhook accepts the token in the path" do
    with_fraud(webhook_token: "s3cret") do
      post_outcome(token: "s3cret")

      assert_response :success
      assert @project.reload.integrity_passed?
    end
  end

  test "the webhook accepts the token in a header" do
    with_fraud(webhook_token: "s3cret") do
      post_outcome(header: "s3cret")

      assert_response :success
      assert @project.reload.integrity_passed?
    end
  end

  test "a token sent in the path is out of the path by the time the app sees it" do
    with_fraud(webhook_token: "s3cret") do
      post_outcome(token: "s3cret")

      assert_response :success
      assert_equal "/webhooks/fraud/outcome", request.path
      assert_not_includes request.filtered_path, "s3cret"
    end
  end

  test "the webhook refuses everything when the deployment says it is off" do
    with_fraud(webhook_token: "s3cret", webhook_disabled: true) do
      post_outcome(token: "s3cret")

      assert_response :unauthorized
      assert @project.reload.integrity_pending?
    end
  end

  test "a malformed timestamp is a missing one rather than a 500" do
    post_outcome(reviewedAt: "sometime on tuesday")

    assert_response :success
    assert @project.reload.integrity_passed?
    assert @project.integrity_checked_at
  end

  test "the webhook stops answering a flood" do
    301.times { post_outcome(status: "rejected") }

    assert_response :too_many_requests
  end

  def post_cleared(cleared_at: "2026-08-20T10:00:00Z", previous: "rejected")
    post fraud_webhook_path,
         params: { event: "outcome.cleared", projectId: "joe-1",
                   previousStatus: previous, clearedAt: cleared_at },
         as: :json
  end

  def post_signed(secret:, timestamp: Time.current.to_i, signature: nil, status: "approved")
    body = { event: "outcome.set", deliveryId: SecureRandom.uuid, eventId: "voyage", projectId: "joe-1",
             outcome: { status: status, reason: nil, trustScore: 8, reviewedAt: "2026-08-19T10:00:00Z" } }.to_json
    signature ||= "sha256=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "#{timestamp}.#{body}")}"
    post fraud_webhook_path, params: body,
                             headers: { "CONTENT_TYPE" => "application/json",
                                        "X-Robert-Timestamp" => timestamp.to_s,
                                        "X-Robert-Signature" => signature }
  end

  def save_artifact(name, content)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots/integrity-check"))
    File.write(Rails.root.join("tmp/screenshots/integrity-check/#{name}"), content)
  end

  test "a signed delivery is accepted when a signing secret is set" do
    with_fraud(webhook_secret: "whsec_test") do
      post_signed(secret: "whsec_test")

      assert_response :success
      assert @project.reload.integrity_passed?
      assert_equal 8, @project.integrity_trust_score
    end
  end

  test "a signed delivery needs no token in the URL, even when a token is configured" do
    with_fraud(webhook_token: "s3cret", webhook_secret: "whsec_test") do
      post_signed(secret: "whsec_test")

      assert_response :success
      assert @project.reload.integrity_passed?
    end
  end

  test "a delivery with no signature, a wrong one or an old timestamp is refused when a secret is set" do
    with_fraud(webhook_token: "s3cret", webhook_secret: "whsec_test") do
      post_outcome
      assert_response :unauthorized

      post_outcome(token: "s3cret")
      assert_response :unauthorized

      post_signed(secret: "whsec_other")
      assert_response :unauthorized

      post_signed(secret: "whsec_test", timestamp: 10.minutes.ago.to_i)
      assert_response :unauthorized

      assert @project.reload.integrity_pending?
    end
  end

  test "a reverted rejection is pending again and takes a second rejection" do
    post_outcome(status: "rejected")
    assert @project.reload.integrity_failed?

    post_cleared

    assert_response :success
    @project.reload
    assert @project.integrity_pending?
    assert_nil @project.integrity_trust_score
    assert_nil @project.integrity_reason
    assert @project.events.any? { it.body.to_s.include?("reverted on Telescreen") }

    post_outcome(status: "rejected", reviewedAt: "2026-08-21T10:00:00Z")
    assert @project.reload.integrity_failed?
  end

  test "a reverted approval holds the reward again until the next outcome" do
    post_outcome
    post_cleared(previous: "approved")
    approve!

    assert @project.reload.integrity_pending?
    assert_not paid?

    post_outcome(reviewedAt: "2026-08-21T10:00:00Z")
    assert paid?
  end

  test "an outcome older than the revert changes nothing when it is delivered late" do
    post_outcome(status: "rejected")
    post_cleared(cleared_at: "2026-08-20T10:00:00Z")

    post_outcome(status: "approved", reviewedAt: "2026-08-19T12:00:00Z")

    assert @project.reload.integrity_pending?
  end

  test "a revert older than the stored outcome, or for a project with no outcome, changes nothing" do
    post_cleared
    assert_response :success
    assert @project.reload.integrity_pending?
    assert_nil @project.integrity_checked_at

    post_outcome(status: "rejected", reviewedAt: "2026-08-21T10:00:00Z")
    post_cleared(cleared_at: "2026-08-20T10:00:00Z")

    assert @project.reload.integrity_failed?
  end

  test "a reviewer sees the trust score and the fraud review link but not the reason" do
    post_outcome(status: "rejected", trustScore: 3, reason: "Internal note: matches a banned account.")

    sign_in_as(create_reviewer)
    get review_project_path(@project)

    assert_response :success
    save_artifact("review_page_as_reviewer.html", response.body)
    assert_includes response.body, "3 / 10"
    assert_not_includes response.body, "matches a banned account"
    assert_includes response.body, "https://telescreen.hackclub.com/robert/by-slug/voyage/projects/joe-1"
    assert_not_includes @project.reload.events.map(&:body).join, "matches a banned account"
  end

  test "the reason is filtered from the request log" do
    post_outcome(status: "rejected", reason: "Internal note: matches a banned account.")

    assert_equal "[FILTERED]", request.filtered_parameters.dig("outcome", "reason")
    assert_equal "rejected", request.filtered_parameters.dig("outcome", "status")
  end

  test "a super admin sees the reason" do
    post_outcome(status: "rejected", trustScore: 3, reason: "Internal note: matches a banned account.")

    sign_in_as(create_user(role: :super_admin))
    get review_project_path(@project)

    assert_response :success
    assert_includes response.body, "Internal note: matches a banned account."
  end

  test "a ship is sent to Telescreen with its own window" do
    project = create_shipped_project(user: connected_user(hackatime_user_id: "42"),
                                     hackatime_names: %w[alpha], repo_url: "https://example.com/repo")
    stub_fraud_create({ "id" => "3f0c6a52-8d7e-4b1f-9a64-2c1e5b7d9f10", "kind" => "hackatime",
                        "state" => "awaiting_review", "created" => true })
    snapshot = project.current_ship_snapshot
    snapshot.update_columns(window_start_at: 3.days.ago)
    sent = nil

    with_fraud { FraudSubmissionJob.perform_now(project.id) }

    assert_requested(:post, fraud_projects_url) do |request|
      sent = JSON.parse(request.body)
      request.headers["Authorization"] == "Bearer ysws_test"
    end
    save_artifact("submission_request.json", JSON.pretty_generate(sent))
    assert_equal "https://example.com/repo", sent["codeUrl"]
    assert_equal %w[alpha], sent["hackatimeProjects"]
    assert_equal({ "start" => snapshot.window_start_at.utc.iso8601, "end" => snapshot.window_end_at.utc.iso8601 },
                 sent["window"])
    assert_equal "3f0c6a52-8d7e-4b1f-9a64-2c1e5b7d9f10", project.reload.fraud_project_id
    assert project.integrity_pending?
  end
end
