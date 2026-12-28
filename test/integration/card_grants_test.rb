# frozen_string_literal: true

require "test_helper"
require "support/fake_hcb"

class CardGrantsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  MERCHANTS = %w[445101234567 9876543210].freeze

  setup do
    Flipper.enable(:hcb_card_grants)
    @admin = create_user(admin: true, name: "Iselda")
    @fulfiller = create_user(role: :fulfiller, name: "Sly")
    @item = ShopItem.create!(name: "Mechanical Keyboard Parts Grant", tier: :grant, kind: :grant,
                             description: "For switches and keycaps.", card_grant_amount: "25.00",
                             merchant_ids: MERCHANTS)
    @item.shop_item_regions.create!(region: :usa, hours: 1)
    HcbConnection.connect!(user: @admin, access_token: "access-0", refresh_token: "refresh-0", expires_at: 2.hours.from_now)
    @hcb = FakeHcb.new(self)
    trust("blue")
  end

  teardown { Flipper.disable(:hcb_card_grants) }

  def trust(level, status: 200)
    stub_request(:get, hackatime_url("/api/v1/authenticated/me"))
      .to_return(status: status, body: { trust_factor: { trust_level: level } }.to_json,
                 headers: { "Content-Type" => "application/json" })
  end

  def buyer(score: 9, **attrs)
    user = create_veteran(address_line_1: "1 Crossroads Way", country: "US", hackatime_user_id: SecureRandom.hex(4),
                          hackatime_access_token: "tok", hackatime_token_expires_at: 1.hour.from_now, **attrs)
    create_project(user: user).update!(integrity_trust_score: score) if score
    user
  end

  def order!(user, quantity: 1, item: @item, run: true)
    sign_in_as user
    post shop_orders_path, params: { item_id: item.id, region: "usa", quantity: quantity }
    order = user.shop_orders.order(:id).last
    assert order, flash[:alert]
    run_jobs if run
    order.reload
  end

  def run_jobs
    3.times { perform_enqueued_jobs(only: [ ShopAutoApproveJob, CardGrantPayoutJob, CardGrantSweepJob ]) }
  end

  def sweep
    CardGrantSweepJob.perform_now
    run_jobs
  end

  def slack_dms
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    enqueued_jobs.select { it["job_class"] == "SlackDmJob" }.map { JSON.generate(it["arguments"].first["blocks"]) }
  end

  def save_page(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots"))
    File.write(Rails.root.join("tmp/screenshots/#{name}.html"), response.body)
  end

  test "a clean order creates one locked grant and later orders top it up, even after a rename" do
    member = buyer(email: "Maker.Upper@Example.com")
    first = order!(member, quantity: 2)

    assert first.fulfilled?, first.card_grant_payout&.error
    _, _, sent = @hcb.writes.sole
    assert_equal 5_000, sent["amount_cents"]
    assert_operator sent["purpose"].length, :<=, 30
    assert sent["purpose"].end_with?("(##{@item.id})")
    assert_match(/For switches and keycaps\..*Voyage reward for "Mechanical Keyboard Parts Grant".*receipt/m, sent["instructions"])
    assert_equal MERCHANTS.join(","), sent["merchant_lock"]
    assert_equal "We've set up your \"#{@item.name}\"", member.notifications.last.title
    dm = slack_dms.last
    [ sent["instructions"], sent["invite_message"], dm ].each do
      assert_includes it, CardGrant::MISUSE
      assert_includes it, "Hack Club's fiscal sponsorship platform"
    end
    [ sent["instructions"], sent["invite_message"], dm ].each { assert_not_includes it, CardGrant::PRE_AUTHORIZATION }
    assert_includes dm, "is ready"

    @item.update!(name: "Keyboard Fund", description: "New words.", card_grant_amount: "30")
    second = order!(member)
    assert second.fulfilled?
    assert_equal 8_000, @hcb.grant["amount_cents"]
    assert_equal "Keyboard Fund (##{@item.id})", @hcb.grant["purpose"]
    assert_equal first.card_grant_payout.card_grant, second.card_grant_payout.card_grant

    get inventory_path
    assert_match(/We sent this through HCB\./, response.body)
    sign_in_as @admin
    get fulfilment_order_path(second)
    assert_select "a[href=?]", "https://hcb.hackclub.com/grants/#{@hcb.grant['id'].delete_prefix('cdg_')}"
    save_page("card_grant_order_paid")
  end

  test "different items and different people get their own grants" do
    other = ShopItem.create!(name: "PCB grant", tier: :grant, kind: :grant, card_grant_amount: "10", merchant_ids: MERCHANTS)
    other.shop_item_regions.create!(region: :usa, hours: 1)
    member = buyer
    order!(member)
    order!(member, item: other)
    order!(buyer)
    assert_equal [ 1_000, 2_500, 2_500 ], @hcb.grants.map { it["amount_cents"] }.sort
  end

  test "a cancelled or expired grant is replaced by a new one" do
    member = buyer
    order!(member)
    @hcb.grant["status"] = "canceled"
    order!(member)
    @hcb.grants.last["status"] = "expired"
    assert order!(member).fulfilled?
    assert_equal [ 2_500 ] * 3, @hcb.grants.map { it["amount_cents"] }
    assert_equal 1, CardGrant.open.count
  end

  test "running a payout again never pays twice" do
    order = order!(buyer)
    3.times { CardGrantPayoutJob.perform_now(order.card_grant_payout.id) }
    sweep
    assert_equal 2_500, @hcb.paid_cents
  end

  test "a payment whose answer is lost is found on HCB, not sent again" do
    member = buyer
    @hcb.lose_answers = true
    created = order!(member)
    assert created.approved?
    assert created.card_grant_payout.sending?

    waiting = order!(member)
    assert waiting.card_grant_payout.pending?, "the second order waits for the first one's answer"
    sweep
    assert_equal 2_500, @hcb.paid_cents

    travel 6.minutes
    sweep
    assert created.reload.fulfilled?
    sweep
    assert waiting.reload.card_grant_payout.sending?
    assert_equal 5_000, @hcb.grant["amount_cents"]

    travel 6.minutes
    sweep
    assert waiting.reload.fulfilled?
    assert_equal 5_000, @hcb.grant["amount_cents"]
  end

  test "a request that never reached HCB is sent again" do
    member = buyer
    stub_request(:post, "#{FakeHcb::BASE}/organizations/ysws-voyage/card_grants").to_timeout
    order = order!(member)
    assert order.card_grant_payout.sending?
    @hcb = FakeHcb.new(self)
    travel 6.minutes
    sweep
    sweep
    assert order.reload.fulfilled?
    assert_equal 2_500, @hcb.paid_cents
  end

  test "admins hear about a payment that HCB keeps failing to process" do
    stub_request(:post, "#{FakeHcb::BASE}/organizations/ysws-voyage/card_grants").to_return(status: 500)
    order = order!(buyer(hackatime_token_expires_at: 1.day.from_now))
    8.times do
      travel 11.minutes
      sweep
    end
    assert order.card_grant_payout.reload.failed?
    assert_equal "HCB didn't process the payment.", order.card_grant_payout.error
    assert_equal 1, @admin.notifications.where("title LIKE '%wasn''t sent%'").count
  end

  test "a payment refused because another job refreshed the token is sent again" do
    url = "#{FakeHcb::BASE}/organizations/ysws-voyage/card_grants"
    revoked = stub_request(:post, url).to_return(status: 401, body: { error: "invalid_auth" }.to_json,
                                                 headers: FakeHcb::JSON_HEADERS)
    order = order!(buyer)
    assert order.card_grant_payout.pending?
    remove_request_stub(revoked)
    sweep
    assert order.reload.fulfilled?
    assert_equal 2_500, @hcb.paid_cents
  end

  test "sending a failed grant again holds it if the buyer has become risky" do
    @hcb.balance_cents = 0
    member = buyer
    order = order!(member)
    assert order.card_grant_payout.failed?
    member.projects.sole.update!(integrity_trust_score: 4)

    @hcb.balance_cents = 10_000
    sign_in_as @admin
    post send_card_grant_fulfilment_order_path(order)
    run_jobs
    assert order.reload.on_hold?
    assert_match(/below 8/, order.hold_reason)
    assert_equal 0, @hcb.paid_cents

    post approve_fulfilment_order_path(order)
    run_jobs
    assert order.reload.fulfilled?
  end

  test "an admin settles a top-up that HCB's total can't confirm" do
    member = buyer
    order!(member)
    @hcb.lose_answers = true
    order = order!(member)
    @hcb.grant["amount_cents"] += 100
    travel 6.minutes
    sweep
    assert order.reload.card_grant_payout.unclear?
    assert_match(/can't tell/, @admin.notifications.last.title)

    sign_in_as @fulfiller
    post confirm_card_grant_fulfilment_order_path(order)
    post fulfil_fulfilment_order_path(order), params: { shop_order: { external_note: "" } }
    post reject_fulfilment_order_path(order), params: { shop_order: { external_note: "No" } }
    assert order.reload.approved?

    sign_in_as @admin
    get fulfilment_order_path(order)
    assert_select "button", text: "Mark as sent"
    assert_select "button", text: "Send again"
    save_page("card_grant_order_unclear")
    post confirm_card_grant_fulfilment_order_path(order)
    assert order.reload.fulfilled?
    sweep
    assert_equal 5_100, @hcb.paid_cents
  end

  test "an order held, rejected, refunded or cancelled before the payout isn't paid" do
    %i[hold reject refund cancel].each do |change|
      member = buyer
      order = order!(member, run: false)
      perform_enqueued_jobs(only: ShopAutoApproveJob)
      assert order.reload.approved?
      case change
      when :hold then assert order.hold!(actor: @admin, reason: "Checking")
      when :reject then assert order.reject!(actor: @admin, note: "No")
      when :refund then assert order.refund!(actor: @admin, note: "No")
      when :cancel then assert_not order.cancellable?, "an approved order can't be cancelled by its buyer"
                        order.refund!(actor: @admin, note: "No")
      end
      run_jobs
    end
    assert_empty @hcb.writes
  end

  test "a low score, an old flag, a failed check or no score holds the order for an admin" do
    low = buyer(score: 7)
    project = low.projects.sole
    project.update!(integrity_trust_score: nil)
    project.update!(integrity_trust_score: 10)

    flagged = buyer
    project = flagged.projects.sole
    project.events.create!(kind: :flagged, actor: @admin, body: "Look")
    project.update_columns(deleted_at: Time.current)

    failed = buyer
    failed.projects.sole.update_columns(integrity_status: Project.integrity_statuses[:failed])
    unscored = buyer(score: nil)

    { low => /below 8/, flagged => /flagged/, failed => /integrity/i, unscored => /fraud score/ }.each do |member, reason|
      order = order!(member)
      assert order.on_hold?, "#{reason.inspect} left the order #{order.status}"
      assert_match reason, order.hold_reason
    end
    assert_empty @hcb.writes
    assert_equal 4, @admin.notifications.where("title LIKE '%needs an admin%'").count
    assert_empty @fulfiller.notifications.where("title LIKE '%needs an admin%'")
  end

  test "a score of exactly 8 is paid" do
    assert order!(buyer(score: 8)).fulfilled?
  end

  test "only an admin can approve a risky order, on every approval path" do
    order = order!(buyer(score: 3))
    sign_in_as @fulfiller
    get fulfilment_order_path(order)
    assert_select "form[action=?]", approve_fulfilment_order_path(order), count: 0
    assert_select "p", text: "Only an admin can approve this card grant."

    post approve_fulfilment_order_path(order)
    assert_equal "Only an admin can approve this card grant.", flash[:alert]
    post release_fulfilment_order_path(order)
    post bulk_approve_fulfilment_orders_path, params: { order_ids: [ order.id ] }
    post send_card_grant_fulfilment_order_path(order)
    post fulfil_fulfilment_order_path(order), params: { shop_order: { external_note: "" } }
    run_jobs
    assert order.reload.on_hold?
    assert_empty @hcb.writes

    sign_in_as @admin
    get fulfilment_order_path(order)
    save_page("card_grant_order_held")
    post approve_fulfilment_order_path(order)
    run_jobs
    assert order.reload.fulfilled?
    assert_equal 2_500, @hcb.paid_cents

    bulk = order!(buyer(score: 3))
    sign_in_as @admin
    post bulk_approve_fulfilment_orders_path, params: { order_ids: [ bulk.id ] }
    run_jobs
    assert bulk.reload.fulfilled?
  end

  test "bulk fulfil skips card grants" do
    HcbConnection.delete_all
    order = order!(buyer)
    assert order.approved?
    sign_in_as @admin
    post bulk_fulfil_fulfilment_orders_path, params: { order_ids: [ order.id ] }
    assert_match(/HCB sends them automatically/, flash[:notice])
    assert order.reload.approved?
  end

  test "someone banned after approval isn't paid unless the ban is overridden" do
    member = buyer
    order = order!(member, run: false)
    perform_enqueued_jobs(only: ShopAutoApproveJob)
    trust(User::HACKATIME_BANNED_LEVEL)
    run_jobs
    assert order.reload.on_hold?
    assert_not order.approve!(actor: @admin)
    assert_empty @hcb.writes

    member.reload.update_columns(hackatime_ban_overridden_at: Time.current)
    assert order.reload.approve!(actor: @admin)
    run_jobs
    assert order.reload.fulfilled?
  end

  test "the payout waits while Hackatime is down and holds when its token is refused" do
    trust(nil, status: 503)
    order = order!(buyer)
    assert order.approved?
    assert order.card_grant_payout.pending?
    trust(nil, status: 401)
    sweep
    assert order.reload.on_hold?
    assert_empty @hcb.writes
  end

  test "admins hear once a day about card grants that have waited over an hour" do
    waiting = @admin.notifications.where(title: "Card grants have been waiting over an hour")
    trust(nil, status: 503)
    first, second = Array.new(2) { order!(buyer(hackatime_token_expires_at: 1.month.from_now)) }
    travel 50.minutes
    sweep
    assert_equal 0, waiting.count

    3.times do
      travel 11.minutes
      sweep
    end
    assert_equal 1, waiting.count
    assert_match(/Hackatime didn't answer/, waiting.first.body)
    assert_equal fulfilment_order_path(first), waiting.first.path
    travel 25.hours
    sweep
    assert_equal 2, waiting.count

    trust("blue")
    sweep
    assert first.reload.fulfilled? && second.reload.fulfilled?
    travel 25.hours
    sweep
    assert_equal 2, waiting.count

    HcbConnection.delete_all
    order!(buyer(hackatime_token_expires_at: 1.month.from_now))
    travel 61.minutes
    sweep
    assert_equal 3, waiting.count
    assert_equal "HCB isn't connected.", waiting.order(:id).last.body
  end

  test "a payout HCB refuses for lack of money tells admins and can be sent again" do
    @hcb.balance_cents = 100
    order = order!(buyer)
    assert order.approved?
    assert order.card_grant_payout.failed?
    assert_match(/enough money/, order.card_grant_payout.error)
    assert_match(/wasn't sent/, @admin.notifications.last.title)
    sweep
    assert_equal 1, @hcb.writes.size

    sign_in_as @fulfiller
    post send_card_grant_fulfilment_order_path(order)
    assert order.card_grant_payout.reload.failed?

    @hcb.balance_cents = 10_000
    sign_in_as @admin
    get fulfilment_order_path(order)
    save_page("card_grant_order_failed")
    post send_card_grant_fulfilment_order_path(order)
    run_jobs
    assert order.reload.fulfilled?
    assert_equal 2_500, @hcb.paid_cents
  end

  test "admins hear about a grant that HCB didn't lock to the merchants" do
    @hcb.keep_merchant_lock = false
    member = buyer
    assert order!(member).fulfilled?
    assert_match(/missing a spending limit/, @admin.notifications.last.title)
    assert order!(member).card_grant_payout.failed?
    assert_equal 2_500, @hcb.paid_cents
  end

  test "an item without merchant IDs is sent with pre-authorization, and later orders top it up" do
    @item.update!(merchant_ids: [], pre_authorization_required: true)
    member = buyer
    assert order!(member).fulfilled?
    _, _, sent = @hcb.writes.sole
    assert_equal [ "", true ], sent.values_at("merchant_lock", "pre_authorization_required")
    dm = slack_dms.last
    [ sent["instructions"], sent["invite_message"], dm ].each { assert_includes it, CardGrant::PRE_AUTHORIZATION }
    assert_includes dm, "needs HCB's approval"
    File.write(Rails.root.join("tmp/screenshots/card_grant_pre_authorization_dm.json"), dm)
    assert_nil @admin.notifications.find_by("title LIKE '%spending limit%'")

    assert order!(member).fulfilled?
    assert_equal 5_000, @hcb.grant["amount_cents"]
  end

  test "turning pre-authorization on starts a new grant instead of topping up an unchecked one" do
    member = buyer
    order!(member)
    assert_equal false, @hcb.grant["pre_authorization_required"]
    @item.update!(pre_authorization_required: true)
    order!(member)
    assert order!(member).fulfilled?
    assert_equal [ [ 2_500, false ], [ 5_000, true ] ],
                 @hcb.grants.map { it.values_at("amount_cents", "pre_authorization_required") }
  end

  test "admins hear about a grant that HCB created without pre-authorization" do
    @item.update!(merchant_ids: [], pre_authorization_required: true)
    @hcb.keep_pre_authorization = false
    order = order!(buyer)
    assert order.fulfilled?
    assert_match(/missing a spending limit/, @admin.notifications.last.title)
    assert_match(/didn't turn on pre-authorization/, order.card_grant_payout.error)
  end

  test "an expired token refreshes once, and a refused refresh asks admins to reconnect" do
    HcbConnection.current.update!(expires_at: 1.minute.ago)
    order!(buyer)
    order!(buyer)
    assert_equal [ "refresh-0" ], @hcb.refreshes
    assert_equal "refresh-1", HcbConnection.current.refresh_token

    HcbConnection.current.update!(expires_at: 1.minute.ago)
    @hcb.refresh_answer = { status: 400, body: { error: "invalid_grant" }.to_json, headers: FakeHcb::JSON_HEADERS }
    order = order!(buyer)
    assert_nil HcbConnection.current
    assert order.card_grant_payout.pending?
    assert_equal "HCB isn't connected", @admin.notifications.last.title

    connect_hcb(@admin)
    assert_equal "HCB connected.", flash[:notice]
    run_jobs
    assert order.reload.fulfilled?
  end

  test "only an admin can connect HCB, with an account that sees the organization's grants" do
    HcbConnection.delete_all
    connect_hcb(@fulfiller)
    assert_nil HcbConnection.current

    @hcb.list_status = 403
    connect_hcb(@admin)
    assert_nil HcbConnection.current
    assert_match(/can't see card grants for ysws-voyage/, flash[:alert])

    @hcb.list_status = 200
    connect_hcb(@admin)
    assert_equal @admin, HcbConnection.current.connected_by
    get admin_config_path
    assert_select "p", text: "Connected by Iselda"
  end

  def connect_hcb(user)
    sign_in_as user
    OmniAuth.config.mock_auth[:hcb] = OmniAuth::AuthHash.new(
      provider: "hcb", uid: "hcb",
      credentials: { token: "new", refresh_token: "new-refresh", expires_at: 2.hours.from_now.to_i, expires: true }
    )
    get "/auth/hcb/callback"
  end

  test "with the flag off, and for items without an amount, orders are sent by hand as before" do
    Flipper.disable(:hcb_card_grants)
    order = order!(buyer(score: 2))
    assert order.placed?
    assert_not order.card_grant?
    sign_in_as @fulfiller
    post fulfil_fulfilment_order_path(order), params: { shop_order: { external_note: "" } }
    assert order.reload.fulfilled?
    assert_empty @hcb.writes
  end

  test "an admin sets the amount and merchant IDs, and mistakes are explained" do
    sign_in_as @admin
    { { card_grant_amount: "12.345" } => /Amount must be in dollars and cents/,
      { card_grant_amount: "0" } => /Amount must be more than \$0/,
      { card_grant_amount: "20", merchant_ids_text: " " } => /Merchant IDs can't be blank/,
      { card_grant_amount: "", merchant_ids_text: "1234" } => /Amount can't be blank/,
      { card_grant_amount: "", merchant_ids_text: "", pre_authorization_required: "1" } => /Amount can't be blank while pre-auth/,
      { merchant_ids_text: "https://amazon.com" } => /isn't a valid merchant ID/ }.each do |fields, message|
      patch admin_shop_item_path(@item), params: { shop_item: fields }
      assert_response :unprocessable_entity
      assert_match message, CGI.unescapeHTML(response.body)
    end
    patch admin_shop_item_path(@item), params: { shop_item: { card_grant_amount: "$1,234.50", merchant_ids_text: "111\n222, 333",
                                                                 regions: { usa: { hours: "1" } } } }
    assert_redirected_to admin_shop_item_path(@item)
    assert_equal 123_450, @item.reload.card_grant_cents
    assert_equal %w[111 222 333], @item.merchant_ids
    patch admin_shop_item_path(@item), params: { shop_item: { merchant_ids_text: "", pre_authorization_required: "1",
                                                                 regions: { usa: { hours: "1" } } } }
    assert_redirected_to admin_shop_item_path(@item)
    assert_equal [ [], true ], [ @item.reload.merchant_ids, @item.pre_authorization_required? ]
    get versions_admin_shop_item_path(@item)
    assert_response :success
  end

  test "the rake tasks list the amounts in the shop text and save a checked list" do
    ShopItem.create!(name: "$15 Steam gift card", kind: :grant)
    ShopItem.create!(name: "Domain grant", kind: :grant, description: "Worth $10 or $20.")
    ShopItem.create!(name: "Mystery grant", kind: :grant)
    ShopItem.create!(name: "Lantern", kind: :fun)
    Rails.application.load_tasks if Rake::Task.tasks.none? { it.name == "card_grants:amounts" }

    out, = capture_io { Rake::Task["card_grants:amounts"].execute }
    rows = CSV.parse(out, headers: true).index_by { it["name"] }
    assert_equal [ "15.00", "found" ], rows["$15 Steam gift card"].values_at("amount", "status")
    assert_equal [ nil, "ambiguous" ], rows["Domain grant"].values_at("amount", "status")
    assert_equal "missing", rows["Mystery grant"]["status"]
    assert_nil rows["Lantern"]

    steam = ShopItem.find_by!(name: "$15 Steam gift card")
    file = Rails.root.join("tmp/card_grants_test.csv")
    laptop = ShopItem.find_by!(name: "Mystery grant")
    File.write(file, <<~CSV)
      item_id,name,amount,merchant_ids,pre_authorization_required
      #{steam.id},#{steam.name},15.00,0555 666,false
      #{laptop.id},#{laptop.name},100,,TRUE
    CSV
    capture_io { Rake::Task["card_grants:save"].execute(Rake::TaskArguments.new([ :path ], [ file.to_s ])) }
    assert_equal [ 1_500, %w[0555 666], false ], [ steam.reload.card_grant_cents, steam.merchant_ids, steam.pre_authorization_required? ]
    assert_equal [ 10_000, [], true ], [ laptop.reload.card_grant_cents, laptop.merchant_ids, laptop.pre_authorization_required? ]
    assert_equal 1, steam.shop_item_versions.count

    File.write(file, "item_id,name,amount,merchant_ids\n#{laptop.id},#{laptop.name},90,777\n")
    capture_io { Rake::Task["card_grants:save"].execute(Rake::TaskArguments.new([ :path ], [ file.to_s ])) }
    assert_equal [ 9_000, %w[777], true ], [ laptop.reload.card_grant_cents, laptop.merchant_ids, laptop.pre_authorization_required? ]
  ensure
    FileUtils.rm_f(file) if file
  end
end
