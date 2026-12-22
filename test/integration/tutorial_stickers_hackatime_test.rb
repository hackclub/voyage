# frozen_string_literal: true

require "test_helper"

class TutorialStickersHackatimeTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  setup do
    @user = create_user(name: "Cornifer", tour_seen_at: nil, address_line_1: "1 Crossroads Way", country: "US")
    @stickers = create_tutorial_reward
    create_tutorial_project(@user)
    sign_in_as(@user)
  end

  def save_page(name)
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots/tutorial-stickers-hackatime"))
    File.write(Rails.root.join("tmp/screenshots/tutorial-stickers-hackatime/#{name}.html"), response.body)
  end

  def dm_texts
    enqueued_jobs.select { it[:job] == SlackDmJob }.map { it[:args].first["text"] }
  end

  def order_stickers
    post shop_orders_path, params: { item_id: @stickers.id, region: "usa", quantity: 1, address_confirm: "1" }
    ShopOrder.last
  end

  def connect_hackatime(trust_level: "blue")
    OmniAuth.config.mock_auth[:hackatime] = hackatime_auth_hash(trust_factor: { trust_level: trust_level, trust_value: 1 })
    get "/auth/hackatime/callback"
  end

  test "ordering without Hackatime holds the stickers and asks for Hackatime instead of confirming the order" do
    order = order_stickers

    assert order.on_hold?
    assert_equal ShopOrder::NO_HACKATIME, order.hold_reason
    assert_equal ShopItem::TUTORIAL_PRICE, @user.reload.spent_coins
    assert_redirected_to overview_path
    assert_equal "Stickers ordered! They'll ship once you link Hackatime.", flash[:notice]

    assert_not Notification.exists?(user: @user, subject: order)
    pin = @user.notifications.hackatime.sole
    assert_equal "Your stickers are on hold", pin.title
    assert_equal new_project_path, pin.path
    assert(dm_texts.any? { it.include?("last step to claim your stickers") })
    assert(dm_texts.none? { it.include?("placed") })
    assert_not LoopsEvent.exists?(user: @user, key: "order_placed")
    assert_empty Airtable::UserRow::AUDIENCES.fetch("voyageTutorialStickersOrdered").call([ @user ])

    follow_redirect!
    save_page("ordered_on_hold")
  end

  test "the Hackatime pin stays first and counted in the bell after the bell is read, beside the identity pin" do
    @user.update!(ysws_eligible: false, verification_status: "pending")
    @user.sync_identity_notice!
    order_stickers
    Notification.record!(user: @user, kind: :follow, title: "@fox followed you", path: overview_path)

    post read_notifications_path
    get overview_path

    assert_select ".notice-count[data-pinned='2']", text: "2"
    assert_select ".alerts li:nth-child(-n+2) .alerts__when", text: "Pinned", count: 2
    assert_select ".alerts li:nth-child(3) .alerts__title", text: "@fox followed you"
    save_page("bell_two_pins")

    get notifications_path
    assert_select ".alerts li:first-child .alerts__title", text: /Your stickers are on hold|verify your identity/
    save_page("notifications_page_pins")
  end

  test "a member with a real project is sent to that project's edit page to connect Hackatime" do
    project = @user.projects.create!(title: "Lantern", description: "A lamp.")

    post skip_tutorial_stickers_shop_path

    assert_equal edit_project_path(project), @user.notifications.hackatime.sole.path
  end

  test "signing in syncs the pin for a member who passed the stickers step before it existed" do
    @user.update!(tutorial_reward_declined_at: 1.week.ago)
    @user.notifications.hackatime.delete_all

    sign_in_as(@user)

    assert_equal "Connect Hackatime", @user.notifications.hackatime.sole.title
  end

  test "linking Hackatime releases the held stickers and sends the order confirmation" do
    order = order_stickers
    clear_enqueued_jobs

    connect_hackatime

    order.reload
    assert order.placed?
    assert_nil order.hold_reason
    assert_not_nil order.released_at
    assert LoopsEvent.exists?(user: @user, key: "order_placed")
    assert(dm_texts.any? { it.include?("Order ##{order.id} placed") })
    assert_equal({ @user.id => order.released_at.to_i },
                 Airtable::UserRow::AUDIENCES.fetch("voyageTutorialStickersOrdered").call([ @user ]).transform_values(&:to_i))
    assert_empty @user.notifications.hackatime
  end

  test "a held order released after the 30-day look-back still reaches the stickers email" do
    order = order_stickers
    order.update_columns(created_at: 40.days.ago)

    connect_hackatime

    assert order.reload.placed?
    assert_includes Airtable::UserRow::AUDIENCES.fetch("voyageTutorialStickersOrdered").call([ @user ]).keys, @user.id
  end

  test "linking Hackatime without an address moves the stickers to the address hold" do
    @user.update!(address_line_1: nil)
    order = order_stickers
    assert_equal ShopOrder::NO_HACKATIME, order.hold_reason

    connect_hackatime

    order.reload
    assert order.on_hold?
    assert_equal ShopOrder::NO_ADDRESS, order.hold_reason
    assert LoopsEvent.exists?(user: @user, key: "order_placed")
    assert_empty @user.notifications.hackatime
    assert_equal Notices::ADD_ADDRESS, Notification.where(user: @user, subject: order).last.body
    assert(dm_texts.any? { it.include?("Order ##{order.id} placed") && it.include?(Notices::ADD_ADDRESS) })
  end

  test "an expired Hackatime token counts as not linked, and refreshing it releases the stickers" do
    @user.update!(hackatime_user_id: "42", hackatime_access_token: "ht_old", hackatime_token_expires_at: 1.day.ago)
    order = order_stickers
    assert_equal ShopOrder::NO_HACKATIME, order.hold_reason

    connect_hackatime

    assert order.reload.placed?
  end

  test "linking a Hackatime account that Hackatime banned moves the stickers to the ban hold without an order message" do
    order = order_stickers
    clear_enqueued_jobs

    connect_hackatime(trust_level: User::HACKATIME_BANNED_LEVEL)

    order.reload
    assert order.on_hold?
    assert_equal User::HACKATIME_HOLD_REASON, order.hold_reason
    assert_not LoopsEvent.exists?(user: @user, key: "order_placed")
    assert(dm_texts.none? { it.include?("Order ##{order.id} placed") })
    ban_dm = dm_texts.find { it.include?("detected as banned") }
    FileUtils.mkdir_p(Rails.root.join("tmp/screenshots/tutorial-stickers-hackatime"))
    File.write(Rails.root.join("tmp/screenshots/tutorial-stickers-hackatime/ban_dm.txt"), ban_dm.to_s)
    assert_includes ban_dm, "Your open shop orders are on hold."
    assert_includes ban_dm, "<https://fraud.hackclub.com/|fraud.hackclub.com>"

    get hackatime_restriction_path
    assert_select "a[href=?]", "https://fraud.hackclub.com/"
  end

  test "lifting a Hackatime ban on stickers ordered without an address moves them to the address hold" do
    @user.update!(address_line_1: nil)
    order = order_stickers
    connect_hackatime(trust_level: User::HACKATIME_BANNED_LEVEL)
    assert_equal User::HACKATIME_HOLD_REASON, order.reload.hold_reason

    @user.override_hackatime_ban!
    assert_equal 0, @user.release_restriction_holds!(announce: true)

    order.reload
    assert order.on_hold?
    assert_equal ShopOrder::NO_ADDRESS, order.hold_reason

    @user.update!(address_line_1: "1 Crossroads Way")
    @user.fill_waiting_addresses!
    assert order.reload.placed?
    assert_includes order.shipping_address, "1 Crossroads Way"
  end

  test "staff can't release or approve held stickers that have no address" do
    @user.update!(address_line_1: nil)
    order = order_stickers
    assert_equal ShopOrder::NO_HACKATIME, order.hold_reason
    staff = create_user(admin: true)

    assert_not order.approve!(actor: staff)
    assert_not order.release!(actor: staff)

    order.reload
    assert order.on_hold?
    assert_equal ShopOrder::NO_HACKATIME, order.hold_reason, "an address arriving later mustn't skip the Hackatime check"
    assert_not_includes order.shipping_address.to_s, "Crossroads"
  end

  test "a staff release keeps an address staff corrected on held stickers" do
    order = order_stickers
    staff = create_user(admin: true)
    assert order.change_shipping!(name: "Cornifer", address: "9 Dirtmouth Lane\nUS", actor: staff)

    assert order.release!(actor: staff)

    assert_equal "9 Dirtmouth Lane\nUS", order.reload.shipping_address
  end

  test "approving held stickers sets the stickers email time and updates the Hackatime notice" do
    order = order_stickers
    order.update_columns(created_at: 40.days.ago, held_at: 40.days.ago)
    @user.update!(verification_status: "verified", ysws_eligible: true)

    assert order.approve!(actor: create_user(admin: true))

    assert_not_nil order.reload.released_at
    assert_equal "Connect Hackatime", @user.notifications.hackatime.sole.title
  end

  test "a staff release fills in an address that arrived during the Hackatime hold" do
    @user.update!(address_line_1: nil)
    order = order_stickers
    @user.update!(address_line_1: "1 Crossroads Way")

    assert order.release!(actor: create_user(admin: true))

    assert order.reload.placed?
    assert_includes order.shipping_address, "1 Crossroads Way"
  end

  test "stickers held from placement and released after a Hackatime ban lifts still reach the stickers email" do
    order = order_stickers
    order.update_columns(created_at: 40.days.ago, held_at: 40.days.ago)
    connect_hackatime(trust_level: User::HACKATIME_BANNED_LEVEL)

    @user.override_hackatime_ban!
    assert_equal 1, @user.release_restriction_holds!(announce: true)

    assert_not_nil order.reload.released_at
    assert_includes Airtable::UserRow::AUDIENCES.fetch("voyageTutorialStickersOrdered").call([ @user ]).keys, @user.id
  end

  test "a staff release of a Hackatime hold queues the automatic approval" do
    order = order_stickers
    clear_enqueued_jobs

    order.release!(actor: create_user(admin: true))

    assert_enqueued_with(job: ShopAutoApproveJob, args: [ order.id ])
  end

  test "rejecting held stickers updates the pinned Hackatime notice" do
    order = order_stickers
    assert_equal "Your stickers are on hold", @user.notifications.hackatime.sole.title

    order.reject!(actor: create_user(admin: true), note: "Duplicate account.")

    assert_equal "Connect Hackatime", @user.notifications.hackatime.sole.title
  end

  test "held stickers are rejected when Hack Club Auth marks the member ineligible" do
    order = order_stickers
    @user.update!(ysws_eligible: false, verification_status: "ineligible")

    @user.settle_waiting_orders!

    assert order.reload.rejected?
  end

  test "a linked member's stickers are placed as before" do
    @user.update!(hackatime_user_id: "42", hackatime_access_token: "ht_live")

    order = order_stickers

    assert order.placed?
    assert LoopsEvent.exists?(user: @user, key: "order_placed")
    assert_equal "Your tutorial stickers are coming!", Notification.where(user: @user, subject: order).last.title
  end

  test "a staff release of a Hackatime hold sends the order confirmation, not the off-hold message" do
    order = order_stickers
    clear_enqueued_jobs

    assert order.release!(actor: create_user(admin: true))

    assert order.reload.placed?
    assert LoopsEvent.exists?(user: @user, key: "order_placed")
    assert(dm_texts.none? { it.include?("off hold") })
    assert_equal "Connect Hackatime", @user.notifications.hackatime.sole.title
  end

  test "a staff hold and release of placed stickers keeps the stickers email time where it was" do
    @user.update!(hackatime_user_id: "42", hackatime_access_token: "ht_live")
    order = order_stickers
    audience = -> { Airtable::UserRow::AUDIENCES.fetch("voyageTutorialStickersOrdered").call([ @user ]).transform_values(&:to_i) }
    before = audience.call

    admin = create_user(admin: true)
    travel 2.days do
      order.hold!(actor: admin, announce: false)
      order.release!(actor: admin, announce: false)
    end

    assert_nil order.reload.released_at
    assert_equal before, audience.call
  end

  test "an order placed before the rule is left alone" do
    order = ShopOrder.create!(user: @user, shop_item: @stickers, item_name: @stickers.name, region: "usa", quantity: 1,
                              status: :placed, shipping_name: "Cornifer", shipping_address: "1 Crossroads Way",
                              unit_coins: ShopItem::TUTORIAL_PRICE, total_coins: ShopItem::TUTORIAL_PRICE)

    @user.update!(hackatime_user_id: "42", hackatime_access_token: "ht_live")

    assert order.reload.placed?
    assert_nil order.released_at
  end

  test "skipping the stickers without Hackatime still sends the last-step nudge" do
    post skip_tutorial_stickers_shop_path

    assert_redirected_to overview_path
    pin = @user.notifications.hackatime.sole
    assert_equal "Connect Hackatime", pin.title
    assert_equal new_project_path, pin.path
    assert(dm_texts.any? { it.include?("Psst, last step") })
  end

  test "skipping the stickers with Hackatime linked sends no nudge" do
    @user.update!(hackatime_user_id: "42", hackatime_access_token: "ht_live")

    post skip_tutorial_stickers_shop_path

    assert_empty @user.notifications.hackatime
    assert(dm_texts.none? { it.include?("Psst, last step") })
  end
end
