# frozen_string_literal: true

require "test_helper"

class ReviewOutcomeMessagesTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  SAVED = Rails.root.join("tmp/screenshots/review-outcome-messages")

  setup do
    @project = create_shipped_project(user: connected_user, title: "Tide <Clock> & Co", hackatime_names: %w[alpha])
    record_ship_hours(@project, seconds: 10 * 3600)
    @user = @project.user
    @reviewer = create_reviewer
  end

  def messages_from
    already = enqueued_jobs.size
    yield
    enqueued_jobs.drop(already)
                 .select { |job| job["job_class"] == "SlackDmJob" }
                 .map { |job| job["arguments"].first.symbolize_keys }
  end

  def verdict_from(&block) = messages_from(&block).select { |m| m[:category] == "verdict" }

  def save(name, text)
    FileUtils.mkdir_p(SAVED)
    File.write(SAVED.join("#{name}.txt"), text)
  end

  def approve(**extra)
    sign_in_as @reviewer
    post review_project_decision_path(@project), params: {
      review_decision: { verdict: "approve", message: "Nice work.", justification: "Commits check out.",
                         technical_features: "A parser.", approved_hours: "10" }.merge(extra)
    }
    assert_redirected_to review_project_path(@project)
  end

  def hold_for_integrity
    @project.update_columns(fraud_project_id: "joe-1", integrity_status: Project.integrity_statuses[:pending])
  end

  def fail_integrity
    post fraud_webhook_path,
         params: { event: "outcome.set", projectId: "joe-1",
                   outcome: { status: "rejected", trustScore: 12, reason: "Commit times look scripted.",
                              reviewedAt: Time.current.iso8601 } },
         as: :json
    assert_response :success
  end

  def correct(hours:, reason:, member_reason: reason)
    review = @project.reload.hour_reviews.sole
    review.update!(airtable_record_id: "recExp", exported_at: Time.current)
    config = Rails.application.config.airtable
    was = config.ysws_base_id
    config.ysws_base_id = "appYsws"
    stub_airtable(airtable_url("/v0/appYsws/#{ERB::Util.url_encode('YSWS Project Submission')}/recExp"),
                  { id: "recExp", fields: {} })
    sign_in_as create_user(admin: true)
    with_airtable do
      post correct_hours_review_unified_review_path(review),
           params: { approved_hours: hours, reason: reason, member_reason: member_reason }
    end
    assert_equal "Hours corrected, in Airtable too.", flash[:notice], "#{response.status} #{flash[:alert]}"
  ensure
    config.ysws_base_id = was
  end

  def bell_titles = @user.notifications.order(:id).pluck(:title).map(&:downcase)

  test "an approval states the hours and every coin the round paid" do
    devlog = create_devlog(@project)
    devlog.approve!(reviewer: @reviewer)
    record_ship_hours(@project, seconds: 10 * 3600)
    before = @user.reload.coins

    sent = verdict_from { approve }.sole
    save("approved", sent[:text])

    earned = @user.reload.coins - before
    assert_equal ShopItem.coins_for_hours(10) + Devlog::MAX_COINS, earned
    assert_includes sent[:text], "Tide &lt;Clock&gt; &amp; Co"
    assert_includes sent[:text], "10.0"
    assert_includes sent[:text], earned.to_s
    assert_includes sent[:text], "Nice work."
  end

  test "an approval held for the integrity check states the hours and no coins" do
    hold_for_integrity

    sent = verdict_from { approve }.sole
    save("approved-held", sent[:text])

    assert_includes sent[:text], "10.0"
    assert_no_match(/coins? (earned|awarded)/i, sent[:text])
    assert_match(/fraud check/, sent[:text])
  end

  test "an approval of a project whose check failed says staff are reviewing it again, without naming the check" do
    @project.update_columns(integrity_status: Project.integrity_statuses[:failed])

    @reviewer = create_user(admin: true)
    sent = verdict_from { approve }.sole
    save("approved-after-failed-check", sent[:text])

    assert_no_match(/still undergoing/, sent[:text])
    assert_match(/double-checking/, sent[:text])
    assert_no_match(/integrity|pass/i, sent[:text])
  end

  test "a failed check before the reward is paid sends one message without the fraud service's words" do
    hold_for_integrity
    approve

    sent = messages_from { fail_integrity }
    save("integrity-failed-before-payout", sent.sole[:text])

    text = sent.sole[:text]
    assert_equal "verdict", sent.sole[:category]
    assert_includes text, "Tide &lt;Clock&gt; &amp; Co"
    assert_match(/permanently rejected/, text)
    assert_match(/didn't pass its fraud check/, text)
    assert_no_match(/scripted|trust|admin/i, text)
    assert_equal 1, bell_titles.grep(/was permanently rejected/).size
  end

  test "a failed check after the reward is paid states the coins removed and blames no admin" do
    approve
    paid = ShopItem.coins_for_hours(10)
    assert @project.reload.reward_released?
    @project.update_columns(fraud_project_id: "joe-1")

    sent = messages_from { fail_integrity }
    save("integrity-failed-after-payout", sent.sole[:text])

    text = sent.sole[:text]
    assert_includes text, "Tide &lt;Clock&gt; &amp; Co"
    assert_includes text, paid.to_s
    assert_no_match(/admin|scripted|trust/i, text)
    assert @project.reload.permanently_rejected?
    assert_equal 0, @project.paid_coins
    assert_equal 1, bell_titles.grep(/was permanently rejected/).size
    assert_no_match(/scripted/i, @user.ledger_entries.pluck(:reason).join)
  end

  test "a failed check on a member with an open order says the order is on hold" do
    hold_for_integrity
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun, stock: 5)
    order = ShopOrder.create!(user: @user, shop_item: item, item_name: item.name, quantity: 1, status: :placed,
                              region: "usa", unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0)

    sent = messages_from { fail_integrity }
    save("integrity-failed-with-order", sent.sole[:text])

    assert_equal "verdict", sent.sole[:category]
    assert_empty @user.notifications.where(subject: order)
    assert_match(/orders are on hold/, @user.notifications.where(subject: @project).order(:id).last.body)
    assert order.reload.on_hold?
    assert_match(/order/i, sent.sole[:text])
  end

  test "a failed check on a rejected project sends one message that covers the held order" do
    hold_for_integrity
    sign_in_as @reviewer
    post review_project_decision_path(@project), params: {
      review_decision: { verdict: "reject", message: "The demo link is dead." }
    }
    assert @project.reload.rejected?
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun, stock: 5)
    order = ShopOrder.create!(user: @user, shop_item: item, item_name: item.name, quantity: 1, status: :placed,
                              region: "usa", unit_coins: 0, total_coins: 0, unit_gems: 0, total_gems: 0)

    sent = messages_from { fail_integrity }
    save("integrity-failed-after-rejection", sent.map { |m| m[:text] }.join("\n\n---\n\n"))

    assert_equal "verdict", sent.sole[:category]
    assert_match(/permanently rejected/, sent.sole[:text])
    assert_match(/orders are on hold/, sent.sole[:text])
    assert order.reload.on_hold?
    assert_empty @user.notifications.where(subject: order)

    passed = messages_from do
      post fraud_webhook_path, params: { event: "outcome.set", projectId: "joe-1",
                                         outcome: { status: "approved", reviewedAt: Time.current.iso8601 } }, as: :json
    end
    save("integrity-passed-after-rejection", passed.map { |m| m[:text] }.join("\n\n---\n\n"))
    assert_match(/You can ship again/, passed.sole[:text])
  end

  test "a failed check on a rejected reship of a paid project keeps the earlier coins" do
    approve
    sign_in_as @user
    post ship_project_path(@project),
         params: { project: { project_type: "software", platforms: %w[web], reship_summary: "Added tides.",
                              used_tutorial: "false" } }
    sign_in_as @reviewer
    post review_project_decision_path(@project), params: {
      review_decision: { verdict: "reject", message: "The demo link is dead." }
    }
    assert @project.reload.rejected?
    @project.update_columns(fraud_project_id: "joe-1")
    paid = @user.reload.coins

    sent = messages_from { fail_integrity }
    @project.reload
    save("integrity-failed-rejected-reship",
         JSON.pretty_generate(integrity_passed: @project.integrity_passed?, flagged: @project.flagged?,
                              coins: @user.reload.coins, messages: sent.pluck(:text)))

    assert_equal false, @project.integrity_passed?
    assert @project.permanently_rejected?
    assert_match(/permanently rejected/, sent.sole[:text])
    assert_equal paid, @user.reload.coins
  end

  test "an hours correction on a paid round states both amounts, the reason and the balance" do
    approve
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun, stock: 5)
    ShopOrder.create!(user: @user, shop_item: item, item_name: item.name, quantity: 1, status: :placed,
                      region: "usa", unit_coins: 3, total_coins: 3, unit_gems: 0, total_gems: 0)

    sent = messages_from do
      correct(hours: "4", reason: "Reviewer counted a tutorial clone.", member_reason: "Typed 10 for 4 <oops>.")
    end
    save("hours-corrected", sent.sole[:text])

    text = sent.sole[:text]
    assert_equal "verdict", sent.sole[:category]
    assert_includes text, "Tide &lt;Clock&gt; &amp; Co"
    assert_includes text, "10.0"
    assert_includes text, "4.0"
    assert_includes text, ShopItem.coins_for_hours(10).to_s
    assert_includes text, ShopItem.coins_for_hours(4).to_s
    assert_includes text, "Typed 10 for 4 &lt;oops&gt;."
    assert_includes text, "*Your coin balance*\n🪙 #{@user.reload.spendable_coins}"
    assert_equal 1, bell_titles.grep(/hours/i).size

    member_text = [ text, *@user.notifications.pluck(:body), *@user.ledger_entries.pluck(:reason) ].join(" ")
    assert_no_match(/tutorial clone/, member_text)
    assert_includes @user.ledger_entries.pluck(:reason), "Typed 10 for 4 <oops>."

    follow_redirect!
    assert_select "label[for=correct_reason] .field-note", text: "staff only"
    assert_select "label[for=correct_member_reason] .field-note", text: "shown to the member"
    assert_select "dd", text: /Reviewer counted a tutorial clone\./
    assert_select "dd", text: /Typed 10 for 4 <oops>\./
    File.write(SAVED.join("hours-corrected-review-page.html"), response.body)
  end

  test "an hours correction on a round not paid yet states the hours and no coin amounts" do
    hold_for_integrity
    approve

    sent = messages_from { correct(hours: "4", reason: "Typed 10 for 4.") }
    save("hours-corrected-unpaid", sent.sole[:text])

    assert_includes sent.sole[:text], "4.0"
    assert_no_match(/coins for this project|coin balance/i, sent.sole[:text])
  end

  test "a correction to the same hours sends nothing" do
    approve

    assert_empty messages_from { correct(hours: "10", reason: "No change.") }
  end

  test "a staff member's name and a draft's title are escaped" do
    sign_in_as create_user(admin: true, name: "<!channel> Lurien")
    create_project(user: @user, title: "Draft <!here> & more")
    VisitDay.record!(@user, on: 10.days.ago.to_date)

    sent = messages_from do
      post message_admin_user_path(@user), params: { message: "Hello." }
      WinBackSweepJob.perform_now
    end
    save("escaped-names", sent.map { |m| m[:text] }.join("\n\n---\n\n"))

    assert_includes sent.first[:text], "&lt;!channel&gt;"
    assert_not_includes sent.first[:text], "<!channel>"
    assert_includes sent.last[:text], "Draft &lt;!here&gt; &amp; more"
  end
end
