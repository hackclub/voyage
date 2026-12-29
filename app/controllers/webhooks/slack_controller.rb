# frozen_string_literal: true

module Webhooks
  # Slack's Events API and interactivity requests, verified by the signing secret.
  class SlackController < ActionController::Base
    include Throttling

    MAX_AGE = 5.minutes

    skip_forgery_protection

    throttle to: 600, within: 1.minute, with: -> { head :too_many_requests }

    before_action :verify_signature!

    def events
      return render(plain: params[:challenge]) if params[:type] == "url_verification"

      event = params[:event]&.to_unsafe_h
      receive(event) if params[:type] == "event_callback" && event.present? && drops_channel?(event["channel"])
      head :ok
    end

    def interactions
      payload = JSON.parse(params.require(:payload))
      action = Array(payload["actions"]).find do |a|
        a["action_id"] == SlackDrop::CLAIM_ACTION || SlackDrop.decoy_action?(a["action_id"])
      end
      return head(:ok) if payload["type"] != "block_actions" || action.nil?

      slack_id = payload.dig("user", "id")
      channel = payload.dig("channel", "id") || SlackDrop.channel_id
      thread_ts = payload.dig("container", "thread_ts")
      raw_value = action["value"].to_s

      if SlackDrop.decoy_action?(action["action_id"])
        drop_id = raw_value.start_with?("decoy-") ? raw_value.split("-", 3)[1] : nil
        handle_decoy(SlackDrop.find_by(id: drop_id), slack_id: slack_id, channel: channel, thread_ts: thread_ts)
        return head(:ok)
      end

      drop = SlackDrop.find_by(id: raw_value)
      return head(:ok) if drop.nil?

      refusal = drop.claim(slack_id)
      if refusal
        blocks = Slack::Blocks.render("slack_drops/refusal", refusal: refusal)
        SlackEphemeralJob.perform_later(channel: drop.channel_id, user: slack_id, text: Slack::Blocks.fallback(blocks),
                                        blocks: blocks, thread_ts: drop.thread_ts)
      end
      head :ok
    rescue JSON::ParserError
      head :bad_request
    end

    private

    def receive(event)
      message = event["subtype"] == "message_changed" ? event["message"] : event

      if message&.dig("room").present?
        SlackHuddle.observe!(channel_id: event["channel"], thread_ts: message["ts"], room: message["room"],
                             joined_at: joined_at(event))
      elsif SlackDrop.counts?(event) && !SlackDrop.repeated?(event) && !SlackDrop.over_user_rate?(event)
        handle_message(event)
      end

      SlackHuddle.enqueue_overdue_drops
    end

    def handle_message(event)
      classifier = Slack::MessageClassifier.new
      behavior = Slack::DropBehavior.new
      kind = classifier.classify(event["text"])
      action = behavior.record_message!(event: event, text: event["text"].to_s, message_kind: kind)
      result = Slack::ActionDispatch.dispatch(
        action, channel: event["channel"], thread_ts: event["thread_ts"], event: event,
                rng_parts: [ event["channel"], event["ts"], event["user"] ]
      )
      behavior.confirm_dispatch!(action, result)
    rescue StandardError => e
      Rails.logger.warn("[slack] drop behavior failed: #{e.class}: #{e.message}")
    end

    def handle_decoy(drop, slack_id:, channel:, thread_ts:)
      text = if drop&.claimed?
        "Too late. #{drop.claimed_by&.slack_id ? "<@#{drop.claimed_by.slack_id}>" : "Someone"} already got it."
      else
        SlackDrop.sample_line("decoy_pressed", rng: Slack::DropRng.for("decoy", drop&.id, slack_id))
      end
      blocks = Slack::Blocks.render("slack_drops/refusal", refusal: SlackDrop::Refusal.new(text: text))
      SlackEphemeralJob.perform_later(channel: channel, user: slack_id, text: Slack::Blocks.fallback(blocks),
                                      blocks: blocks, thread_ts: thread_ts)
    end

    # Only the huddle's opening message knows when its first participants joined.
    def joined_at(event)
      started = event.dig("room", "date_start").to_i
      event["subtype"] == "huddle_thread" && started.positive? ? Time.zone.at(started) : Time.current
    end

    def drops_channel?(channel)
      SlackDrop.enabled? && channel.present? && channel == SlackDrop.channel_id
    end

    def verify_signature!
      secret = Rails.application.config.slack.signing_secret
      timestamp = request.headers["X-Slack-Request-Timestamp"].to_s
      signature = request.headers["X-Slack-Signature"].to_s
      return head(:unauthorized) if secret.blank? || timestamp.blank? || signature.blank?
      return head(:unauthorized) if (Time.current.to_i - timestamp.to_i).abs > MAX_AGE.to_i

      expected = "v0=#{OpenSSL::HMAC.hexdigest('SHA256', secret, "v0:#{timestamp}:#{request.raw_post}")}"
      head :unauthorized unless ActiveSupport::SecurityUtils.secure_compare(expected, signature)
    end
  end
end
