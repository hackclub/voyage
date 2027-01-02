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

  # Ways the sweep could fail: it needs a token the member no longer has; one failed lookup stops the rest;
  # the public level replaces a more detailed stored one; members with nothing in review are looked up.
  test "a ban on a member who stopped visiting takes their ship out of the review queue, and lifting it puts it back" do
    failing = create_shipped_project(title: "Lookup fails")
    gone = create_shipped_project(title: "Stopped visiting")
    suspected = create_shipped_project(title: "Ordinary")
    failing.user.update_columns(hackatime_user_id: "50")
    gone.user.update_columns(hackatime_user_id: "51", hackatime_access_token: nil, hackatime_trust_level: "blue")
    suspected.user.update_columns(hackatime_user_id: "52", hackatime_trust_level: "yellow")
    create_user(hackatime_user_id: "53")
    stub_public_trust("50", status: 500)
    stub_public_trust("51", level: "red")
    stub_public_trust("52", level: "blue")

    HackatimeTrustSweepJob.perform_now

    assert_equal "yellow", suspected.user.reload.hackatime_trust_level
    assert_not_requested :get, hackatime_url("/api/v1/users/53/trust_factor")
    sign_in_as create_reviewer
    get review_root_path
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/review_queue_after_trust_sweep.html"), response.body)
    assert_select "h3", text: "Ordinary"
    assert_select "h3", text: "Lookup fails"
    assert_select "h3", text: "Stopped visiting", count: 0

    stub_public_trust("51", level: "blue")
    HackatimeTrustSweepJob.perform_now
    get review_root_path
    assert_select "h3", text: "Stopped visiting"
  end

  test "with more members than one run may look up, consecutive runs cover everyone once" do
    users = Array.new(6) { |i| create_shipped_project(title: "Ship #{i}").user }
    users.each_with_index do |user, i|
      user.update_columns(hackatime_user_id: (60 + i).to_s)
      stub_public_trust((60 + i).to_s, level: "blue")
    end

    stub_const(HackatimeTrustSweepJob, :USERS_PER_RUN, 2) do
      3.times do |run|
        travel_to(Time.utc(2027, 1, 2, 12) + run * HackatimeTrustSweepJob::INTERVAL) { HackatimeTrustSweepJob.perform_now }
      end
    end

    6.times { |i| assert_requested :get, hackatime_url("/api/v1/users/#{60 + i}/trust_factor"), times: 1 }
  end

  private

  def stub_public_trust(account, level: nil, status: 200)
    stub_request(:get, hackatime_url("/api/v1/users/#{account}/trust_factor"))
      .to_return(status: status, body: { trust_level: level }.to_json, headers: { "Content-Type" => "application/json" })
  end

  def stub_hackatime_me(level)
    stub_request(:get, hackatime_url("/api/v1/authenticated/me"))
      .to_return(status: 200,
                 body: { id: 42, trust_factor: { trust_level: level, trust_value: 1 } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end
end
