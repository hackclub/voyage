# frozen_string_literal: true

require "test_helper"

class SlackDropsTest < ActionDispatch::IntegrationTest
  include ActiveJob::TestHelper

  CHANNEL = "CVOYAGE"
  SECRET = "signing-secret"
  ARTIFACTS = Rails.root.join("tmp/slack_drops")

  setup do
    Rails.application.config.slack.token = "xoxb-test"
    Rails.application.config.slack.signing_secret = SECRET
    Rails.application.config.slack.drops_channel_id = CHANNEL
    @original_slack_drops_config = Marshal.load(Marshal.dump(Rails.application.config.slack_drops.to_h))
    @posted = []
    stub_request(:post, slack_url("chat.postMessage")).to_return do |request|
      @posted << JSON.parse(request.body)
      slack_ok(ts: "1700000100.000#{@posted.size}")
    end
    @ephemerals = []
    stub_request(:post, slack_url("chat.postEphemeral")).to_return do |request|
      @ephemerals << JSON.parse(request.body)
      slack_ok
    end
    @updates = []
    stub_request(:post, slack_url("chat.update")).to_return do |request|
      @updates << JSON.parse(request.body)
      slack_ok
    end
    @reactions = []
    stub_request(:post, slack_url("reactions.add")).to_return do |request|
      @reactions << JSON.parse(request.body)
      slack_ok
    end
    @statuses = []
    stub_request(:post, slack_url("assistant.threads.setStatus")).to_return do |request|
      @statuses << JSON.parse(request.body)
      slack_ok
    end
    disable_side_effects!
  end

  teardown do
    Rails.application.config.slack.token = nil
    Rails.application.config.slack.signing_secret = nil
    Rails.application.config.slack.drops_channel_id = nil
    Rails.application.config.slack_drops = ActiveSupport::OrderedOptions.new.update(@original_slack_drops_config.deep_symbolize_keys) if @original_slack_drops_config
  end

  test "answers Slack's url verification challenge" do
    post_event({ type: "url_verification", challenge: "abc123" }, wrap: false)

    assert_response :success
    assert_equal "abc123", response.body
  end

  test "refuses a request with a bad signature" do
    post "/webhooks/slack/events", params: { type: "url_verification", challenge: "x" }.to_json,
                                   headers: { "Content-Type" => "application/json",
                                              "X-Slack-Request-Timestamp" => Time.current.to_i.to_s,
                                              "X-Slack-Signature" => "v0=nope" }

    assert_response :unauthorized
  end

  test "refuses a correctly signed request older than five minutes" do
    post_event({ type: "url_verification", challenge: "x" }, wrap: false, at: 6.minutes.ago)

    assert_response :unauthorized
  end

  test "tracks huddle participants from the huddle thread message and its edits" do
    start_huddle(participants: %w[UALICE], started: 10.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")

    assert_equal "1700000000.000100", huddle.thread_ts
    assert huddle.present_for?("UALICE", 5.minutes)
    assert_not_nil huddle.next_drop_at

    update_huddle(participants: %w[UALICE UBOB])
    assert huddle.reload.participants.key?("UBOB")
    assert_not huddle.present_for?("UBOB", 5.minutes)

    update_huddle(participants: %w[UBOB])
    assert_not huddle.reload.participants.key?("UALICE")

    update_huddle(participants: [], has_ended: true)
    assert huddle.reload.ended?
  end

  test "a due huddle drop posts a claim button in the huddle thread" do
    create_user(slack_id: "UALICE")
    create_user(slack_id: "UBOB")
    start_huddle(participants: %w[UALICE UBOB], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: %w[UALICE UBOB])

    perform_enqueued_jobs { SlackHuddleDropJob.perform_now(huddle.id) }

    drop = SlackDrop.huddle.last
    assert_equal huddle, drop.slack_huddle
    post = @posted.last
    assert_equal CHANNEL, post["channel"]
    assert_equal huddle.thread_ts, post["thread_ts"]
    buttons = post["blocks"].flat_map { |block| block["elements"].to_a }.select { |e| e["type"] == "button" }
    assert_equal 3, buttons.size
    real = buttons.find { |b| b["action_id"] == SlackDrop::CLAIM_ACTION }
    assert_equal drop.id.to_s, real["value"]
    decoys = buttons.select { |b| SlackDrop.decoy_action?(b["action_id"]) }
    assert_equal 2, decoys.size
    assert_equal 2, decoys.map { |b| b["action_id"] }.uniq.size
    assert_operator huddle.reload.next_drop_at, :>, Time.current
    save_artifact("huddle_drop_message", post)
  end

  test "a huddle with one person settled in gets no drop, but the next one is still scheduled" do
    start_huddle(participants: %w[UALICE], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    update_huddle(participants: %w[UALICE UBOB])
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: %w[UALICE UBOB])

    perform_enqueued_jobs { SlackHuddleDropJob.perform_now(huddle.id) }

    assert_empty SlackDrop.all
    assert_empty @posted
    assert_operator huddle.reload.next_drop_at, :>, Time.current
  end

  test "a huddle with one verified member and a Slack account without one gets no drop" do
    create_user(slack_id: "UALICE")
    start_huddle(participants: %w[UALICE UALT], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: %w[UALICE UALT])

    perform_enqueued_jobs { SlackHuddleDropJob.perform_now(huddle.id) }

    assert_empty SlackDrop.all
    assert_empty @posted
  end

  test "a huddle drop is not posted once the huddle has ended" do
    start_huddle(participants: %w[UALICE], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: [], has_ended: true)

    perform_enqueued_jobs { SlackHuddleDropJob.perform_now(huddle.id) }

    assert_empty SlackDrop.all
    assert huddle.reload.ended?
  end

  test "someone in the huddle for over five minutes claims the drop and Cecil congratulates them" do
    alice = create_user(slack_id: "UALICE")
    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_response :success
    assert_equal alice, drop.reload.claimed_by
    assert_equal 2, alice.ledger_entries.slack_drop.sum(:coins)
    congrats = @posted.last
    assert_equal drop.thread_ts, congrats["thread_ts"]
    assert_includes congrats["text"], "<@UALICE>"
    assert_equal drop.message_ts, @updates.last["ts"]
    assert_empty @ephemerals
    save_artifact("huddle_drop_claimed", { congratulation: congrats, updated_drop: @updates.last })
  end

  test "only the first claim pays" do
    alice = create_user(slack_id: "UALICE")
    bob = create_user(slack_id: "UBOB")
    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago, "UBOB" => 10.minutes.ago })

    perform_enqueued_jobs do
      claim(drop, "UALICE")
      claim(drop, "UBOB")
    end

    assert_equal 2, alice.ledger_entries.slack_drop.sum(:coins)
    assert_equal 0, bob.ledger_entries.slack_drop.count
    assert_match(/already/i, @ephemerals.last["text"])
    assert_equal "UBOB", @ephemerals.last["user"]
  end

  test "refuses someone who joined the huddle under five minutes ago" do
    create_user(slack_id: "UALICE")
    drop = huddle_drop(participants: { "UALICE" => 2.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_equal "UALICE", @ephemerals.last["user"]
    assert_equal drop.thread_ts, @ephemerals.last["thread_ts"]
    assert_includes @ephemerals.last["text"], "more than five minutes"
  end

  test "refuses someone who isn't in the huddle at all" do
    create_user(slack_id: "UALICE")
    drop = huddle_drop(participants: { "UBOB" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_includes @ephemerals.last["text"], "more than five minutes"
  end

  test "refuses someone with no Voyage account" do
    drop = huddle_drop(participants: { "USTRANGER" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "USTRANGER") }

    assert_nil drop.reload.claimed_at
    assert_includes @ephemerals.last["text"], "don't have an account"
  end

  test "refuses someone whose identity isn't verified" do
    create_user(slack_id: "UALICE", ysws_eligible: false, verification_status: "pending")
    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_equal "UALICE", @ephemerals.last["user"]
    assert_match(/verif/i, @ephemerals.last["text"])
    save_artifact("unverified_refusal", @ephemerals.last)
  end

  test "refuses a claim that would take someone past the drop limit for the last 7 days" do
    assert_equal 6, SlackDrop::COIN_LIMIT
    alice = create_user(slack_id: "UALICE")
    old = message_drop("1700000060.000001")
    LedgerEntry.grant!(user: alice, kind: :slack_drop, source: old, coins: SlackDrop::COIN_LIMIT)
    alice.ledger_entries.slack_drop.update_all(created_at: 8.days.ago)

    first = message_drop("1700000070.000001")
    perform_enqueued_jobs { claim(first, "UALICE") }
    assert_equal alice, first.reload.claimed_by

    topped_up = message_drop("1700000080.000001")
    LedgerEntry.grant!(user: alice, kind: :slack_drop, source: topped_up,
                       coins: SlackDrop::COIN_LIMIT - first.coins - 1)
    second = message_drop("1700000090.000001")
    perform_enqueued_jobs { claim(second, "UALICE") }

    assert_nil second.reload.claimed_at
    assert_equal SlackDrop::COIN_LIMIT - 1, alice.ledger_entries.slack_drop.where(created_at: 7.days.ago..).sum(:coins)
    assert_equal "UALICE", @ephemerals.last["user"]
    assert_includes @ephemerals.last["text"], "#{SlackDrop::COIN_LIMIT} coins"
    assert_includes @ephemerals.last["text"], "7 days"
    save_artifact("drop_limit_refusal", @ephemerals.last)
  end

  test "refuses someone who has aged out" do
    create_user(slack_id: "UALICE", aged_out: true)
    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_match(/over 18/i, @ephemerals.last["text"])
  end

  test "refuses someone banned on Hackatime" do
    alice = create_user(slack_id: "UALICE", hackatime_trust_level: "red")
    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago })

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_includes @ephemerals.last["text"], "banned on Hackatime"

    sign_in_as(create_user(admin: true))
    get "/admin/users/#{alice.id}"
    assert_includes response.body, "Can't collect Slack drops while banned on Hackatime."
    save_artifact("admin_user_drops_hackatime_banned", response.body, ext: "html")
  end

  test "an admin disables and re-enables someone's drops from their user page" do
    admin = create_user(admin: true)
    alice = create_user(slack_id: "UALICE")
    sign_in_as(admin)

    post "/admin/users/#{alice.id}/disable_drops"
    assert_redirected_to "/admin/users/#{alice.id}"
    assert alice.reload.slack_drops_disabled?
    follow_redirect!
    assert_includes response.body, "Enable Slack drops"
    save_artifact("admin_user_drops_disabled", response.body, ext: "html")

    drop = huddle_drop(participants: { "UALICE" => 10.minutes.ago })
    perform_enqueued_jobs { claim(drop, "UALICE") }
    assert_nil drop.reload.claimed_at
    assert_includes @ephemerals.last["text"], "An admin has disabled your ability to collect drops"

    post "/admin/users/#{alice.id}/enable_drops"
    assert_not alice.reload.slack_drops_disabled?
    assert_equal 2, AdminAction.where(target: alice, action: %w[user.drops_disabled user.drops_enabled]).count
  end

  test "a participant can't disable drops" do
    alice = create_user(slack_id: "UALICE")
    sign_in_as(create_user)

    post "/admin/users/#{alice.id}/disable_drops"

    assert_not alice.reload.slack_drops_disabled?
  end

  test "every few hundred channel messages drops coins anyone verified can claim" do
    force_drop!
    bob = create_user(slack_id: "UBOB")

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOT", ts: "1700000200.000009", bot_id: "B1"))
      post_event(message_event(user: "UBOB", ts: "1700000200.000010", channel: "COTHER"))
      assert_empty SlackDrop.all

      post_event(message_event(user: "UBOB", ts: "1700000200.000011"))
    end

    drop = SlackDrop.messages.sole
    assert_nil drop.thread_ts
    assert_nil @posted.last["thread_ts"]
    assert_predicate drop.message_ts, :present?
    save_artifact("message_drop_message", @posted.last)

    perform_enqueued_jobs { claim(drop, "UBOB") }

    assert_equal bob, drop.reload.claimed_by
    assert_equal drop.message_ts, @posted.last["thread_ts"]
  end

  test "after the program ends, no drops are made and an open drop can't be claimed" do
    create_user(slack_id: "UBOB")
    open_drop = message_drop("1700000500.000001")
    Setting.current.update!(program_ends_on: Date.yesterday)
    Setting.current.update_columns(slack_messages_until_drop: 1)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700000500.000002"))
      claim(open_drop, "UBOB")
    end

    assert_equal [ open_drop ], SlackDrop.all.to_a
    assert_nil open_drop.reload.claimed_at
    assert_includes @ephemerals.last["text"], "The program has ended. Coin drops can't be claimed anymore."
    save_artifact("program_over_refusal", @ephemerals.last)
  end

  test "no drops are made before launch" do
    start_huddle(participants: %w[UALICE UBOB], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: %w[UALICE UBOB])
    Setting.current.update!(launch_stage: "rsvp")
    Setting.current.update_columns(slack_messages_until_drop: 1)

    perform_enqueued_jobs do
      SlackHuddleDropJob.perform_now(huddle.id)
      post_event(message_event(user: "UBOB", ts: "1700000400.000001"))
    end

    assert_empty SlackDrop.all
    assert_empty @posted
  end

  test "the same message repeated in a burst does not trigger extra behavior" do
    disable_side_effects!
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    activity = Slack::DropBehavior.new.send(:cfg, :activity)
    expected = (activity[:message_points] * 3) + (activity[:unique_user_points] * 2) + (activity[:begging_points] * 2)

    assert_difference -> { Setting.current.reload.slack_drop_activity_score }, expected do
      perform_enqueued_jobs do
        4.times { |i| post_event(message_event(user: "UBOB", ts: "1700000300.00000#{i}", text: "free coins pls")) }
        post_event(message_event(user: "UBOB", ts: "1700000300.000005", text: "  FREE coins   PLS "))
        post_event(message_event(user: "UALICE", ts: "1700000300.000006", text: "free coins pls"))
        post_event(message_event(user: "UBOB", ts: "1700000300.000007", text: "something else"))
      end
    end
  ensure
    Rails.cache = original_cache
  end

  test "one person's distinct messages count at most five a minute toward activity" do
    disable_side_effects!
    original_cache = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new

    travel_to Time.zone.at(1_800_000_000) do
      8.times { |i| post_event(message_event(user: "UBOB", ts: "1700000400.00000#{i}")) }
      post_event(message_event(user: "UALICE", ts: "1700000400.000009"))
      score = Setting.current.reload.slack_drop_activity_score
      activity = Slack::DropBehavior.new.send(:cfg, :activity)
      assert_equal (6 * activity[:message_points]) + (2 * activity[:unique_user_points]), score

      travel 1.minute
      post_event(message_event(user: "UBOB", ts: "1700000460.000001"))
      assert_operator Setting.current.reload.slack_drop_activity_score, :>=, score
    end
    save_artifact("per_user_rate", Setting.current.slice(:slack_drop_activity_score))
  ensure
    Rails.cache = original_cache
  end

  test "a drop left unclaimed for 24 hours can't be claimed" do
    alice = create_user(slack_id: "UALICE")
    drop = message_drop("1700000500.000001")
    drop.update_columns(created_at: (SlackDrop::CLAIMABLE_FOR + 1.minute).ago)

    perform_enqueued_jobs { claim(drop, "UALICE") }

    assert_nil drop.reload.claimed_at
    assert_equal 0, alice.ledger_entries.slack_drop.count
    assert_includes @ephemerals.last["text"], "expired"
    save_artifact("expired_claim", @ephemerals.last)
  end

  test "a decoy button does not claim the drop" do
    alice = create_user(slack_id: "UALICE")
    drop = message_drop("1700000900.000001")

    perform_enqueued_jobs do
      post_interaction(payload(action_id: SlackDrop::DECOY_ACTION, value: "decoy-#{drop.id}-0", user: "UALICE"))
    end

    assert_nil drop.reload.claimed_at
    assert_equal 0, alice.ledger_entries.slack_drop.count
    assert_includes SlackDrop.lines("decoy_pressed"), @ephemerals.last["text"].delete_prefix("⚠️ ")
  end

  test "drops respect the daily limit" do
    force_drop!
    Setting.current.update_columns(slack_drop_daily_count: Slack::DropBehavior.new.daily_limit, slack_drop_daily_count_on: Date.current)

    post_event(message_event(user: "UBOB", ts: "1700000900.000099"))
    assert_empty SlackDrop.all
  end

  test "begging gets a contextual reaction from the bot" do
    config = Rails.application.config.slack_drops
    config[:reactions][:enabled] = true
    config[:reactions][:chance_quiet] = 1.0
    config[:reactions][:cooldown_seconds] = 0
    config[:reactions][:begging] = [ "eyes" ]
    Setting.current.update_columns(slack_drop_reactions_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001000.000001", text: "please drop coins"))
    end

    assert_equal 1, @reactions.size
    assert_equal "eyes", @reactions.last["name"]
    assert_equal CHANNEL, @reactions.last["channel"]
    assert_equal "1700001000.000001", @reactions.last["timestamp"]
    assert_empty @posted
    save_artifact("reaction", @reactions.last)
  end

  test "hype gets prewritten chatter from the same bot identity" do
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = true
    config[:chatter][:chance_quiet] = 1.0
    config[:chatter][:cooldown_seconds] = 0
    config[:chatter][:min_gap_after_drop_seconds] = 0
    config[:greetings][:enabled] = false
    config[:lore][:enabled] = false
    Setting.current.update_columns(slack_drop_chatter_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001005.000001", text: "pog lets go"))
    end

    assert_equal 1, @posted.size
    assert_includes SlackDrop.lines("chatter_hype"), @posted.last["text"]
    assert_nil @posted.last["username"]
    assert_nil @posted.last["icon_url"]
    save_artifact("chatter", @posted.last)
  end

  test "a status question gets a threaded reply" do
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = true
    config[:status_replies][:enabled] = true
    config[:status_replies][:chance] = 1.0
    config[:greetings][:enabled] = false
    config[:lore][:enabled] = false
    Setting.current.update_columns(slack_drop_chatter_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001005.000002", text: "when is the next drop?"))
    end

    assert_equal 1, @posted.size
    assert_equal "1700001005.000002", @posted.last["thread_ts"]
    assert_includes SlackDrop.lines("chatter_status"), @posted.last["text"]
    save_artifact("status_reply", @posted.last)
  end

  test "a channel drop posts a typing placeholder before the claim message" do
    force_drop!
    config = Rails.application.config.slack_drops
    config[:status][:enabled] = true
    config[:status][:chance_quiet] = 1.0
    config[:status][:delay_seconds_min] = 0
    config[:status][:delay_seconds_max] = 0
    Setting.current.update_columns(slack_drop_status_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001010.000001"))
    end

    drop = SlackDrop.messages.sole
    assert_equal 1, @posted.size
    assert_includes SlackDrop.lines("drop_typing"), @posted.first["text"]
    final = @updates.last
    assert_equal drop.reload.text, final["text"]
    buttons = final["blocks"].flat_map { |block| block["elements"].to_a }.select { |e| e["type"] == "button" }
    assert_equal 3, buttons.size
    assert_equal 1, buttons.count { |b| b["action_id"] == SlackDrop::CLAIM_ACTION }
    assert_equal 2, buttons.count { |b| SlackDrop.decoy_action?(b["action_id"]) }
    save_artifact("drop_typing_signal", { placeholder: @posted.first, updated: final })
  end

  test "a threaded huddle drop sets an assistant status before posting" do
    create_user(slack_id: "UALICE")
    create_user(slack_id: "UBOB")
    start_huddle(participants: %w[UALICE UBOB], started: 20.minutes.ago)
    huddle = SlackHuddle.find_by!(room_id: "R1")
    huddle.update!(next_drop_at: 1.minute.ago)
    stub_huddle_history(participants: %w[UALICE UBOB])
    config = Rails.application.config.slack_drops
    config[:status][:enabled] = true
    config[:status][:chance_quiet] = 1.0
    config[:status][:delay_seconds_min] = 0
    config[:status][:delay_seconds_max] = 0
    Setting.current.update_columns(slack_drop_status_enabled: true)

    perform_enqueued_jobs { SlackHuddleDropJob.perform_now(huddle.id) }

    assert_equal 1, @statuses.size
    assert_equal huddle.thread_ts, @statuses.last["thread_ts"]
    assert_equal 1, @posted.size
    assert_equal huddle.thread_ts, @posted.last["thread_ts"]
    save_artifact("huddle_status_signal", @statuses.last)
  end

  test "bot actions are registered and easy to extend" do
    Slack::BotAction.load_actions!
    keys = Slack::BotAction.registry.map { |klass| klass.name.demodulize.underscore }
    assert_includes keys, "drop"
    assert_includes keys, "reaction"
    assert_includes keys, "chatter"
    assert_includes keys, "greeting"
    assert_includes keys, "status_reply"
    assert_includes keys, "lore"
    assert_includes keys, "huddle_chatter"
    assert_includes keys, "broke_chatter"
    assert_includes keys, "low_balance_chatter"
    assert_includes keys, "high_hype_chatter"

    custom = Class.new(Slack::BotAction) do
      def self.priority = 1

      def call(_context) = Slack::DropAction.new(kind: :chatter, category: "custom")
    end
    assert_includes Slack::BotAction.registry, custom
  ensure
    Slack::BotAction.registry.delete(custom) if custom
  end

  test "an admin can toggle behavior and budget settings from the slack drops page" do
    admin = create_user(admin: true)
    sign_in_as(admin)

    patch behavior_admin_slack_drops_path, params: { setting: {
      slack_drop_chatter_enabled: "1",
      slack_drop_reactions_enabled: "1",
      slack_drop_status_enabled: "0",
      slack_drop_donations_enabled: "0",
      slack_drop_budget_enabled: "1",
      slack_drop_daily_allowance: "25"
    } }

    assert_redirected_to admin_slack_drops_path
    setting = Setting.current.reload
    assert setting.slack_drop_chatter_enabled?
    assert setting.slack_drop_reactions_enabled?
    assert_not setting.slack_drop_status_enabled?
    assert_not setting.slack_drop_donations_enabled?
    assert setting.slack_drop_budget_enabled?
    assert_equal 25, setting.slack_drop_daily_allowance
    action = AdminAction.where(action: "settings.updated").last
    assert_equal admin, action.actor
    assert_equal({ "from" => "false", "to" => "true" }, action.details["slack_drop_chatter_enabled"])

    follow_redirect!
    assert_includes response.body, "Drops budget"
    assert_includes response.body, "Daily allowance"
    assert_includes response.body, "Add coins now"
    save_artifact("admin_slack_drops_behavior", response.body, ext: "html")
  end

  test "an admin can add coins to the drop budget from the slack drops page" do
    admin = create_user(admin: true)
    sign_in_as(admin)
    Setting.current.update!(slack_drop_coin_balance: 0)

    post budget_admin_slack_drops_path, params: { coins: 15 }

    assert_redirected_to admin_slack_drops_path
    assert_equal 15, Setting.current.reload.slack_drop_coin_balance
    action = AdminAction.where(action: "settings.slack_drop_budget_added").last
    assert_equal admin, action.actor
    assert_equal "15", action.details["coins"]
    assert_equal "15", action.details["balance"]
    save_artifact("admin_budget_added", action.details)

    post budget_admin_slack_drops_path, params: { coins: "0" }
    assert_redirected_to admin_slack_drops_path
    assert_equal 15, Setting.current.reload.slack_drop_coin_balance
  end

  test "the daily allowance credits the budget once a day" do
    Setting.current.update!(slack_drop_daily_allowance: 12, slack_drop_coin_balance: 0,
                            slack_drop_allowance_granted_on: Date.yesterday)

    post_event(message_event(user: "UBOB", ts: "1700001200.000001"))

    setting = Setting.current.reload
    assert_equal 12, setting.slack_drop_coin_balance
    assert_equal Date.current, setting.slack_drop_allowance_granted_on

    SlackDropAllowanceJob.perform_now
    assert_equal 12, Setting.current.reload.slack_drop_coin_balance

    travel_to Date.current + 1.day do
      SlackDropAllowanceJob.perform_now
      assert_equal 24, Setting.current.reload.slack_drop_coin_balance
    end
  end

  test "the bot says it is out of coins when the drop budget is empty" do
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = true
    config[:broke_chatter][:chance_quiet] = 1.0
    config[:chatter][:chance_quiet] = 0.0
    Setting.current.update!(slack_drop_budget_enabled: true, slack_drop_coin_balance: 0)
    Setting.current.update_columns(slack_drop_chatter_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001300.000001"))
    end

    assert_empty SlackDrop.all
    assert_equal 1, @posted.size
    assert_includes SlackDrop.lines("chatter_broke"), @posted.last["text"]
    save_artifact("broke_chatter", @posted.last)
  end

  test "the bot uses low balance chatter when the drop budget is running low" do
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = true
    config[:low_balance_chatter][:chance_quiet] = 1.0
    config[:chatter][:chance_quiet] = 0.0
    Setting.current.update!(slack_drop_budget_enabled: true, slack_drop_coin_balance: 5)
    Setting.current.update_columns(slack_drop_chatter_enabled: true)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001300.000002"))
    end

    assert_empty SlackDrop.all
    assert_equal 1, @posted.size
    assert_includes SlackDrop.lines("chatter_low_coins"), @posted.last["text"]
    save_artifact("low_balance_chatter", @posted.last)
  end

  test "the bot uses high hype chatter when the channel is very active" do
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = true
    config[:high_hype_chatter][:chance_active] = 1.0
    config[:chatter][:chance_active] = 0.0
    Setting.current.update_columns(slack_drop_chatter_enabled: true, slack_drop_activity_score: 45,
                                   slack_drop_last_signal_at: Time.current, slack_drop_daily_count_on: Date.current)

    perform_enqueued_jobs do
      post_event(message_event(user: "UBOB", ts: "1700001300.000003"))
    end

    assert_empty SlackDrop.all
    assert_equal 1, @posted.size
    assert_includes SlackDrop.lines("chatter_hype_high"), @posted.last["text"]
    save_artifact("high_hype_chatter", @posted.last)
  end

  test "an order of a funding shop item credits the budget and a refund takes it back" do
    item = funded_shop_item
    user = funded_buyer
    order = ShopOrder.place(user: user, item: item, region: "usa", quantity: 1)

    assert order.persisted?
    assert_equal 39, order.total_coins
    setting = Setting.current.reload
    assert_equal 39, setting.slack_drop_coin_balance
    assert_equal 39, setting.slack_drop_total_donated
    assert_equal 39, order.reload.slack_drop_funded_coins

    assert order.refund!(actor: nil)
    setting = Setting.current.reload
    assert_equal 0, setting.slack_drop_coin_balance
    assert_equal 39, setting.slack_drop_total_donated
    assert_equal 0, order.reload.slack_drop_funded_coins
    assert_equal 0, order.debit_slack_drop_funding!
    save_artifact("donation_funding", { balance: setting.slack_drop_coin_balance,
                                        total_donated: setting.slack_drop_total_donated })
  end

  test "cancelling or rejecting a funded order takes its coins back unless kept" do
    admin = create_user(admin: true)
    item = funded_shop_item
    user = funded_buyer

    cancelled = ShopOrder.place(user: user, item: item, region: "usa", quantity: 1)
    assert cancelled.cancel!
    assert_equal 0, Setting.current.reload.slack_drop_coin_balance

    kept = ShopOrder.place(user: user, item: item, region: "usa", quantity: 1)
    assert kept.reject!(actor: admin, note: "No", keep_coins: true)
    assert_equal 39, Setting.current.reload.slack_drop_coin_balance
    assert_equal 39, kept.reload.slack_drop_funded_coins

    rejected = ShopOrder.place(user: user, item: item, region: "usa", quantity: 1)
    assert rejected.reject!(actor: admin, note: "No")
    assert_equal 39, Setting.current.reload.slack_drop_coin_balance
    assert_equal 0, rejected.reload.slack_drop_funded_coins
  end

  test "turning donations off stops orders funding the budget" do
    Setting.current.update!(slack_drop_donations_enabled: false)
    item = funded_shop_item
    user = funded_buyer
    order = ShopOrder.place(user: user, item: item, region: "usa", quantity: 1)

    assert order.persisted?
    assert_equal 0, Setting.current.reload.slack_drop_coin_balance
    assert_equal 0, order.reload.slack_drop_funded_coins
  end

  test "a drop needs donated budget when the budget requirement is on" do
    item = funded_shop_item
    buyer = funded_buyer
    force_drop!
    Setting.current.update!(slack_drop_budget_enabled: true)

    post_event(message_event(user: "UBOB", ts: "1700001100.000001"))
    assert_empty SlackDrop.all
    assert_equal 0, Setting.current.reload.slack_drop_daily_count

    assert ShopOrder.place(user: buyer, item: item, region: "usa", quantity: 1).persisted?
    assert_equal 39, Setting.current.reload.slack_drop_coin_balance

    post_event(message_event(user: "UBOB", ts: "1700001100.000002"))

    drop = SlackDrop.messages.sole
    assert_equal 2, drop.coins
    setting = Setting.current.reload
    assert_equal 37, setting.slack_drop_coin_balance
    assert_equal 1, setting.slack_drop_daily_count
    save_artifact("budgeted_drop", { drop_id: drop.id, balance: setting.slack_drop_coin_balance })
  end

  test "an admin can mark a shop item as funding slack drops" do
    admin = create_user(admin: true)
    item = ShopItem.create!(name: "Donation pin", tier: :micro, kind: :fun)
    item.shop_item_regions.create!(region: :usa, hours: 1)
    sign_in_as(admin)

    patch admin_shop_item_path(item), params: { shop_item: {
      funds_slack_drops: "1",
      regions: { usa: { available: "1", hours: "1" } }
    } }

    assert_redirected_to admin_shop_item_path(item)
    assert item.reload.funds_slack_drops?
    follow_redirect!
    assert_includes response.body, "Funds Slack drops"
    save_artifact("funding_shop_item", response.body, ext: "html")
  end

  private

  def funded_shop_item
    item = ShopItem.create!(name: "Drop fund", tier: :micro, kind: :fun, funds_slack_drops: true)
    item.shop_item_regions.create!(region: :usa, hours: 6)
    item
  end

  def funded_buyer
    user = create_user(address_line_1: "1 Crossroads Way", country: "US")
    2.times { LedgerEntry.grant!(user: user, kind: :granted, coins: LedgerEntry::MAX_ADJUSTMENT, reason: "Test funds") }
    user
  end

  def force_drop!
    disable_side_effects!
    config = Rails.application.config.slack_drops
    config[:drops][:base_chance] = 1.0
    config[:drops][:max_chance] = 1.0
    config[:drops][:unclaimed_block_seconds] = 0
    config[:drops][:cooldown_seconds] = 0
  end

  def disable_side_effects!
    config = Rails.application.config.slack_drops
    config[:chatter][:enabled] = false
    config[:reactions][:enabled] = false
    config[:status][:enabled] = false
    config[:drops][:base_chance] = 0.0
    config[:drops][:chat_chance_per_signal] = 0.0
    config[:drops][:bot_activity_chance_per_signal] = 0.0
    config[:drops][:max_chance] = 0.0
    Setting.current.update_columns(slack_drop_chatter_enabled: false, slack_drop_reactions_enabled: false, slack_drop_status_enabled: false,
                                   slack_drop_daily_count: 0, slack_drop_daily_count_on: Date.current)
  end

  def slack_ok(**body)
    { status: 200, body: { ok: true, **body }.to_json, headers: { "Content-Type" => "application/json" } }
  end

  def signed_headers(body, at: Time.current)
    timestamp = at.to_i.to_s
    digest = OpenSSL::HMAC.hexdigest("SHA256", SECRET, "v0:#{timestamp}:#{body}")
    { "X-Slack-Request-Timestamp" => timestamp, "X-Slack-Signature" => "v0=#{digest}" }
  end

  def post_event(event, wrap: true, at: Time.current)
    payload = wrap ? { type: "event_callback", event_id: SecureRandom.hex(4), event: event } : event
    body = payload.to_json
    post "/webhooks/slack/events", params: body,
                                   headers: { "Content-Type" => "application/json" }.merge(signed_headers(body, at: at))
  end

  def claim(drop, slack_id)
    post_interaction(payload(action_id: SlackDrop::CLAIM_ACTION, value: drop.id.to_s, user: slack_id, drop: drop))
  end

  def post_interaction(payload)
    body = URI.encode_www_form(payload: payload.to_json)
    post "/webhooks/slack/interactions", params: body,
                                         headers: { "Content-Type" => "application/x-www-form-urlencoded" }
                                                    .merge(signed_headers(body))
  end

  def payload(action_id:, value:, user:, drop: nil)
    drop ||= SlackDrop.find_by(id: value)
    {
      type: "block_actions",
      user: { id: user },
      channel: { id: (drop&.channel_id || CHANNEL) },
      container: { message_ts: drop&.message_ts, thread_ts: drop&.thread_ts },
      actions: [ { action_id: action_id, value: value } ]
    }
  end

  def room(participants:, started: Time.current, has_ended: false)
    { id: "R1", date_start: started.to_i, date_end: has_ended ? Time.current.to_i : 0,
      participants: participants, has_ended: has_ended, channels: [ CHANNEL ] }
  end

  def start_huddle(participants:, started:)
    post_event({ type: "message", subtype: "huddle_thread", channel: CHANNEL, user: participants.first,
                 ts: "1700000000.000100", room: room(participants: participants, started: started) })
  end

  def update_huddle(participants:, has_ended: false)
    post_event({ type: "message", subtype: "message_changed", channel: CHANNEL,
                 message: { subtype: "huddle_thread", ts: "1700000000.000100",
                            room: room(participants: participants, has_ended: has_ended) } })
  end

  def stub_huddle_history(participants:, has_ended: false)
    stub_slack("conversations.history", ok: true, messages: [
      { type: "message", subtype: "huddle_thread", ts: "1700000000.000100",
        room: room(participants: participants, has_ended: has_ended) }
    ])
  end

  def huddle_drop(participants:)
    huddle = SlackHuddle.create!(channel_id: CHANNEL, room_id: "R1", thread_ts: "1700000000.000100",
                                 participants: participants.transform_values(&:iso8601))
    SlackDrop.create!(kind: :huddle, slack_huddle: huddle, channel_id: CHANNEL,
                      thread_ts: huddle.thread_ts, message_ts: "1700000050.000001", coins: 2,
                      text: "Oh! Someone dropped 2 coins.")
  end

  def message_drop(message_ts)
    SlackDrop.create!(kind: :messages, channel_id: CHANNEL, message_ts: message_ts, coins: 2)
  end

  def message_event(user:, ts:, channel: CHANNEL, bot_id: nil, text: "hi #{ts}")
    { type: "message", channel: channel, user: user, text: text, ts: ts, bot_id: bot_id }.compact
  end

  def save_artifact(name, content, ext: "json")
    FileUtils.mkdir_p(ARTIFACTS)
    File.write(ARTIFACTS.join("#{name}.#{ext}"), ext == "json" ? JSON.pretty_generate(content) : content)
  end
end
