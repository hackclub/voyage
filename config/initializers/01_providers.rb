# frozen_string_literal: true

Rails.application.config.app_url = ENV.fetch("APP_URL", "http://localhost:3000").chomp("/")

Rails.application.config.hack_club_auth = ActiveSupport::OrderedOptions.new
# OmniAuth's OIDC request fails without a client id, and test runs outside the main checkout have no .env.
Rails.application.config.hack_club_auth.client_id =
  ENV["HACKCLUB_CLIENT_ID"].presence || ("test-client-id" if Rails.env.test?)
Rails.application.config.hack_club_auth.client_secret =
  ENV["HACKCLUB_CLIENT_SECRET"].presence || ("test-client-secret" if Rails.env.test?)
Rails.application.config.hack_club_auth.base_url =
  ENV.fetch("HACKCLUB_AUTH_URL", "https://auth.hackclub.com").chomp("/")

Rails.application.config.hackatime = ActiveSupport::OrderedOptions.new
Rails.application.config.hackatime.client_id = ENV["HACKATIME_CLIENT_ID"].presence
Rails.application.config.hackatime.client_secret = ENV["HACKATIME_CLIENT_SECRET"].presence
Rails.application.config.hackatime.base_url =
  ENV.fetch("HACKATIME_URL", "https://hackatime.hackclub.com").chomp("/")

Rails.application.config.lapse = ActiveSupport::OrderedOptions.new
Rails.application.config.lapse.client_id = ENV["LAPSE_CLIENT_ID"].presence
Rails.application.config.lapse.client_secret = ENV["LAPSE_CLIENT_SECRET"].presence
Rails.application.config.lapse.base_url =
  ENV.fetch("LAPSE_API_URL", "https://api.lapse.hackclub.com").chomp("/")
Rails.application.config.lapse.site_url =
  ENV.fetch("LAPSE_URL", "https://lapse.hackclub.com").chomp("/")
# Lookout redirects its video and thumbnail URLs to lookout.hackclub-assets.com; older recordings live on lapse-legacy.
Rails.application.config.lapse.media_hosts = %w[
  https://lookout.hackclub.com https://lookout.hackclub-assets.com https://lapse-legacy.hackclub-assets.com
]

Rails.application.config.github = ActiveSupport::OrderedOptions.new
Rails.application.config.github.token =
  ((ENV["GITHUB_TOKEN"].presence || ENV["GITHUB_PAT"].presence) unless Rails.env.test?)
Rails.application.config.github.base_url =
  ENV.fetch("GITHUB_API_URL", "https://api.github.com").chomp("/")
Rails.application.config.github.raw_url = "https://raw.githubusercontent.com"

Rails.application.config.youtube = ActiveSupport::OrderedOptions.new
Rails.application.config.youtube.api_key = (ENV["YOUTUBE_API_KEY"].presence unless Rails.env.test?)
Rails.application.config.youtube.base_url =
  ENV.fetch("YOUTUBE_API_URL", "https://www.googleapis.com/youtube/v3").chomp("/")

# The key is optional; it raises the rate limit from 60 requests a minute to 600.
Rails.application.config.ships = ActiveSupport::OrderedOptions.new
Rails.application.config.ships.api_key = (ENV["SHIPS_API_KEY"].presence unless Rails.env.test?)
Rails.application.config.ships.base_url =
  ENV.fetch("SHIPS_API_URL", "https://ships.hackclub.com/api/v2").chomp("/")

Rails.application.config.slack = ActiveSupport::OrderedOptions.new
Rails.application.config.slack.base_url =
  ENV.fetch("SLACK_API_URL", "https://slack.com/api").chomp("/")
Rails.application.config.slack.token =
  unless Rails.env.test?
    Rails.application.credentials.dig(:slack, :bot_token).presence ||
      ENV["SLACK_BOT_TOKEN"].presence
  end
# Both blank turns LoopsSyncCheckJob off. The email is the Slack channel's own address, so Loops' test email
# shows up as a post there; the bot needs channels:history in that channel.
Rails.application.config.slack.sync_check_email = ENV["LOOPS_SYNC_CHECK_EMAIL"].presence
Rails.application.config.slack.sync_check_channel = ENV["LOOPS_SYNC_CHECK_CHANNEL"].presence
# Posting as Cecil or Annie needs the bot's chat:write.customize scope.
Rails.application.config.slack.npc_senders = ENV["SLACK_NPC_SENDERS"] == "1"
# Blank refuses every inbound Slack request, so drops stay off until it is set.
Rails.application.config.slack.signing_secret =
  unless Rails.env.test?
    Rails.application.credentials.dig(:slack, :signing_secret).presence ||
      ENV["SLACK_SIGNING_SECRET"].presence
  end
Rails.application.config.slack.drops_channel_id = ENV["SLACK_DROPS_CHANNEL_ID"].presence
Rails.application.config.slack.join_channel_ids =
  ENV.fetch("SLACK_JOIN_CHANNEL_IDS") { Rails.env.production? ? "C09JWLZ8Z7D,C0C42UAN44X,C0C5F8JGX4H" : "" }
     .split(",").map(&:strip).compact_blank
Rails.application.config.slack.client_id = ENV["SLACK_CLIENT_ID"].presence
Rails.application.config.slack.client_secret = ENV["SLACK_CLIENT_SECRET"].presence
Rails.application.config.slack.workspace_url =
  ENV.fetch("SLACK_WORKSPACE_URL", "https://hackclub.slack.com").chomp("/")

# HCB staff register the OAuth app; an admin then connects the account that pays card grants on /admin/config.
Rails.application.config.hcb = ActiveSupport::OrderedOptions.new
Rails.application.config.hcb.client_id = (ENV["HCB_CLIENT_ID"].presence unless Rails.env.test?)
Rails.application.config.hcb.client_secret = (ENV["HCB_CLIENT_SECRET"].presence unless Rails.env.test?)
Rails.application.config.hcb.base_url =
  (Rails.env.test? ? nil : ENV["HCB_URL"]).presence&.chomp("/") || "https://hcb.hackclub.com"
Rails.application.config.hcb.organization = ENV.fetch("HCB_ORGANIZATION", "ysws-voyage")

Rails.application.config.airtable = ActiveSupport::OrderedOptions.new
Rails.application.config.airtable.base_url =
  ENV.fetch("AIRTABLE_API_URL", "https://api.airtable.com").chomp("/")
Rails.application.config.airtable.base_id = ENV["AIRTABLE_BASE_ID"].presence
Rails.application.config.airtable.users_table = ENV.fetch("AIRTABLE_USERS_TABLE", "Users")
Rails.application.config.airtable.transactions_table =
  ENV.fetch("AIRTABLE_TRANSACTIONS_TABLE", "Transactions")
Rails.application.config.airtable.rsvps_table = ENV.fetch("AIRTABLE_RSVPS_TABLE", "RSVPs")
Rails.application.config.airtable.ysws_base_id =
  ENV["AIRTABLE_YSWS_BASE_ID"].presence || Rails.application.config.airtable.base_id
Rails.application.config.airtable.ysws_table =
  ENV.fetch("AIRTABLE_YSWS_TABLE", "YSWS Project Submission")
Rails.application.config.airtable.field_prefix = ENV.fetch("AIRTABLE_FIELD_PREFIX", "Loops")
Rails.application.config.airtable.unified_db_url_prefix =
  ENV["UNIFIED_DB_URL_PREFIX"].presence
Rails.application.config.airtable.pat =
  unless Rails.env.test?
    Rails.application.credentials.dig(:airtable, :pat).presence || ENV["AIRTABLE_PAT"].presence
  end

Rails.application.config.fraud = ActiveSupport::OrderedOptions.new
Rails.application.config.fraud.base_url =
  ENV.fetch("FRAUD_API_URL", "https://telescreen.hackclub.com").chomp("/")
Rails.application.config.fraud.event_slug = ENV.fetch("FRAUD_EVENT_ID", "voyage")
Rails.application.config.fraud.api_key =
  unless Rails.env.local?
    Rails.application.credentials.dig(:fraud, :api_key).presence || ENV["FRAUD_API_KEY"].presence
  end
# webhook_token guards the one inbound route; unset means the route is open (see the production guard below).
# Not read in test, like the API key: a developer's .env would change how the suite's webhook requests are checked.
inbound = Rails.env.test? ? {} : ENV
Rails.application.config.fraud.webhook_token = inbound["FRAUD_WEBHOOK_TOKEN"].presence
Rails.application.config.fraud.webhook_secret = inbound["FRAUD_WEBHOOK_SECRET"].presence
Rails.application.config.fraud.webhook_disabled = inbound["FRAUD_WEBHOOK_DISABLED"].present?
Rails.application.config.fraud.telescreen_url =
  ENV.fetch("TELESCREEN_URL", "https://telescreen.hackclub.com").chomp("/")
# The key of the "hours to deflate" review field on the Telescreen event; unset, no outcome holds a payout for a deduction.
Rails.application.config.fraud.deflate_field = ENV["FRAUD_DEFLATE_FIELD"].presence

# A missing Slack token would otherwise fail silently, since a failed DM send is never surfaced to participants.
if Rails.env.production? && Rails.application.config.slack.token.blank? &&
   ENV["SLACK_DISABLED"].blank?
  raise <<~MESSAGE
    No Slack bot token.

    Set credentials `slack.bot_token` (bin/rails credentials:edit) or the
    SLACK_BOT_TOKEN environment variable.

    To run without the bot on purpose, set SLACK_DISABLED=1. Every DM will be
    skipped and logged, and Slack handles will not be sourced.
  MESSAGE
end

# An "approved" outcome here triggers Project#release_reward!, which pays out, so an unchecked route is a payout button.
if Rails.env.production? && Rails.application.config.fraud.webhook_secret.blank? &&
   Rails.application.config.fraud.webhook_token.blank? &&
   !Rails.application.config.fraud.webhook_disabled
  raise <<~MESSAGE
    No fraud webhook signing secret or token.

    Set FRAUD_WEBHOOK_SECRET to the signing secret Telescreen shows for the
    outcome webhook. Without it the route falls back to a token in the URL,
    FRAUD_WEBHOOK_TOKEN.

    To run without the webhook on purpose, set FRAUD_WEBHOOK_DISABLED=1. The
    route will refuse every request, and integrity outcomes will only ever
    reach the app when an admin looks them up.
  MESSAGE
end

# Required in production: every OAuth redirect_uri is built from it, and production checks the Host header against it.
if Rails.env.production? && ENV["APP_URL"].blank?
  raise <<~MESSAGE
    No APP_URL.

    Set it to the origin this app is reached on, scheme included, for example
    APP_URL=https://voyage.hackclub.com. It is the base of every OAuth
    redirect_uri and the Host production accepts requests for.
  MESSAGE
end
