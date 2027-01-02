# frozen_string_literal: true

require "test_helper"

class HackatimeBanTest < ActionDispatch::IntegrationTest
  test "connecting a banned Hackatime account locks the site behind a banner" do
    user = sign_in_as(create_veteran)

    OmniAuth.config.mock_auth[:hackatime] =
      hackatime_auth_hash(trust_factor: { trust_level: "red", trust_value: 1 })
    get "/auth/hackatime/callback"
    assert user.reload.hackatime_restricted?

    [ overview_path, profile_settings_path, projects_path, shop_path, root_path ].each do |path|
      get path
      assert_redirected_to hackatime_restriction_path, "#{path} should be closed to a banned account"
    end

    follow_redirect!
    assert_response :forbidden
    assert_select "[role=alert]", text: /banned on Hackatime/
    assert_select "form[action='#{sign_out_path}']"

    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/hackatime_ban_restricted.html"), response.body)
  end

  test "a banned member can't lift the ban by connecting a different Hackatime account" do
    user = sign_in_as(create_user(hackatime_user_id: "42", hackatime_access_token: "ht_old",
                                  hackatime_trust_level: "red", hackatime_trust_checked_at: Time.current))

    OmniAuth.config.mock_auth[:hackatime] =
      hackatime_auth_hash(uid: "99", token: "ht_clean", trust_factor: { trust_level: "blue", trust_value: 1 })
    get "/auth/hackatime/callback"

    assert_response :unprocessable_content
    assert_select "p", text: /That isn't the Hackatime account on your profile\./
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots/security-guards"))
    File.write(Rails.root.join("tmp/screenshots/security-guards/hackatime_other_account.html"), response.body)
    user.reload
    assert_equal "42", user.hackatime_user_id
    assert_equal "ht_old", user.hackatime_access_token
    assert user.hackatime_restricted?

    OmniAuth.config.mock_auth[:hackatime] =
      hackatime_auth_hash(uid: "42", token: "ht_new", trust_factor: { trust_level: "blue", trust_value: 1 })
    get "/auth/hackatime/callback"

    assert_response :success
    assert_equal "ht_new", user.reload.hackatime_access_token
    assert_not user.hackatime_restricted?, "the same account still picks up a lifted ban"
  end

  test "a banned account can't spend coins it already has" do
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun)
    item.shop_item_regions.create!(region: :usa, hours: 1)
    buyer = create_veteran(address_line_1: "1 Crossroads Way", country: "US",
                           hackatime_trust_level: "red")
    sign_in_as(buyer)

    post shop_orders_path, params: { item_id: item.id, region: "usa", quantity: 1, address_confirm: "1" }

    assert_redirected_to hackatime_restriction_path
    assert_response :see_other
    assert_empty buyer.shop_orders
  end

  test "a banned account can still sign out" do
    sign_in_as(create_user(hackatime_trust_level: "red"))

    delete sign_out_path

    assert_redirected_to root_path
    get settings_path
    assert_redirected_to root_path, "signed out, so bounced to sign in rather than the ban page"
  end

  test "a banned account's non-HTML request to the ban page gets a bare 403" do
    sign_in_as(create_user(hackatime_trust_level: "red"))

    get hackatime_restriction_path, headers: { "Accept" => "application/json" }

    assert_response :forbidden
    assert_empty response.body
  end

  test "an admin override lets a banned user back in, and clearing it locks them out again" do
    user = create_user(hackatime_trust_level: "red")
    admin = create_user(admin: true)

    sign_in_as(admin)
    get admin_user_path(user)
    assert_select "body", text: /Banned on Hackatime/

    post override_hackatime_ban_admin_user_path(user)
    assert user.reload.hackatime_ban_overridden?
    assert AdminAction.exists?(actor: admin, target: user, action: "user.hackatime_ban_overridden")

    sign_in_as(user)
    get overview_path
    assert_response :success
    assert_select "[role=alert]", text: /banned on Hackatime/, count: 0

    sign_in_as(admin)
    post clear_hackatime_ban_override_admin_user_path(user)
    assert_not user.reload.hackatime_ban_overridden?
    assert AdminAction.exists?(actor: admin, target: user, action: "user.hackatime_ban_override_cleared")

    sign_in_as(user)
    get overview_path
    assert_redirected_to hackatime_restriction_path
  end

  test "a stale trust level is re-checked in the background and a ban takes effect" do
    user = create_user(hackatime_access_token: "ht_live", hackatime_user_id: "42")
    stub_hackatime_me("red")

    perform_enqueued_jobs(only: HackatimeTrustCheckJob) { sign_in_as(user) }

    assert_equal "red", user.reload.hackatime_trust_level
    assert_not_nil user.hackatime_trust_checked_at

    get overview_path
    assert_redirected_to hackatime_restriction_path
  end

  test "a lifted ban unlocks the account and drops the old override" do
    user = create_user(hackatime_access_token: "ht_live", hackatime_trust_level: "red",
                       hackatime_ban_overridden_at: 1.day.ago, hackatime_trust_checked_at: 2.hours.ago)
    stub_hackatime_me("blue")

    perform_enqueued_jobs(only: HackatimeTrustCheckJob) { sign_in_as(user) }

    get overview_path
    assert_response :success
    user.reload
    assert_equal "blue", user.hackatime_trust_level
    assert_nil user.hackatime_ban_overridden_at, "a later ban needs a fresh override"
    assert_not user.hackatime_restricted?
  end

  test "orders held for a Hackatime ban go back to where they were once Hackatime lifts it" do
    item = ShopItem.create!(name: "Pocket Lantern", tier: :micro, kind: :fun)
    user = create_veteran(hackatime_access_token: "ht_live", hackatime_user_id: "42")
    order = ShopOrder.create!(user: user, shop_item: item, item_name: item.name, quantity: 1, region: "usa",
                              status: :approved, approved_at: 1.day.ago, unit_coins: 10, total_coins: 10,
                              unit_gems: 0, total_gems: 0)
    user.record_hackatime_trust!(User::HACKATIME_BANNED_LEVEL)
    assert order.reload.on_hold?

    user.update_columns(hackatime_trust_checked_at: 2.hours.ago)
    stub_hackatime_me("blue")
    perform_enqueued_jobs(only: HackatimeTrustCheckJob) { sign_in_as(user) }

    assert order.reload.approved?
    get overview_path
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/hackatime_ban_lifted.html"), response.body)
  end

  test "a refresh refused by Hackatime records the ban before disconnecting" do
    user = create_user(hackatime_access_token: "ht_live", hackatime_trust_checked_at: Time.current)
    project = create_project(user: user, hackatime_names: [ "thing" ])
    stub_request(:get, hackatime_url("/api/v1/authenticated/projects"))
      .with(query: hash_including({})).to_return(status: 403)
    stub_hackatime_me("red")

    HackatimeRefreshJob.perform_now(project.id)

    user.reload
    assert_equal "red", user.hackatime_trust_level
    assert_not user.hackatime_connected?
  end

  # Ways the sweep could fail: it needs a token the member no longer has; it skips members past the first batch;
  # an account Hackatime doesn't return loses its stored level; members with nothing in review are looked up.
  test "a ban on a member who stopped visiting takes their ship out of the review queue, and lifting it puts it back" do
    Rails.application.config.hackatime.admin_api_key = "test-admin-key"
    missing = create_shipped_project(title: "Not on Hackatime").user
    ordinary = create_shipped_project(title: "Ordinary").user
    gone = create_shipped_project(title: "Stopped visiting").user
    missing.update_columns(hackatime_user_id: "50", hackatime_trust_level: "green")
    ordinary.update_columns(hackatime_user_id: "51")
    gone.update_columns(hackatime_user_id: "52", hackatime_access_token: nil, hackatime_trust_level: "blue")
    create_user(hackatime_user_id: "53")
    stub_trust_batch("50,51", 51 => "yellow")
    stub_trust_batch("52", 52 => "red")

    stub_const(Hackatime::AdminClient, :MAX_IDS, 2) { HackatimeTrustSweepJob.perform_now }

    assert_equal "green", missing.reload.hackatime_trust_level
    assert_equal "yellow", ordinary.reload.hackatime_trust_level
    sign_in_as create_reviewer
    get review_root_path
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/review_queue_after_trust_sweep.html"), response.body)
    assert_select "h3", text: "Ordinary"
    assert_select "h3", text: "Not on Hackatime"
    assert_select "h3", text: "Stopped visiting", count: 0

    stub_trust_batch("50,51,52", 51 => "yellow", 52 => "blue")
    HackatimeTrustSweepJob.perform_now
    get review_root_path
    assert_select "h3", text: "Stopped visiting"
  ensure
    Rails.application.config.hackatime.admin_api_key = nil
  end

  private

  def stub_trust_batch(ids, levels)
    stub_request(:get, hackatime_url("/api/admin/v1/user/info_batch"))
      .with(query: { ids: ids }, headers: { "Authorization" => "Bearer test-admin-key" })
      .to_return(status: 200, body: { users: levels.map { |id, level| { id: id, trust_level: level } } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end

  def stub_hackatime_me(level)
    stub_request(:get, hackatime_url("/api/v1/authenticated/me"))
      .to_return(status: 200,
                 body: { id: 42, trust_factor: { trust_level: level, trust_value: 1 } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end
end
