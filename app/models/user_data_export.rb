# frozen_string_literal: true

# Everything a member entered or earned, as one JSON document they can download.
# Staff-only fields (review notes, fraud scores, admin notes) and credentials are left out.
class UserDataExport
  USER_FIELDS = %w[username name first_name last_name email phone birthday country state city postal_code
                   address_first_name address_last_name address_line_1 address_line_2 bio tagline
                   time_zone slack_id hackatime_username lapse_handle verification_status ysws_eligible
                   streak_days longest_streak_days avatar_parts portrait sigil card_color profile_frame
                   guild experience_level muted_notices muted_notification_kinds fishing_rod fishing_bait
                   message_boats_owned leaderboard_hidden created_at].freeze
  PROJECT_FIELDS = %w[id title description repo_url demo_url project_type platforms status
                      shipped_at released_at deleted_at created_at updated_at].freeze
  DEVLOG_FIELDS = %w[id project_id body link status covered_seconds created_at edited_at].freeze
  LEDGER_FIELDS = %w[id kind reason coins gems xp source_type source_id created_at].freeze
  ORDER_FIELDS = %w[id item_name quantity option_values status unit_coins total_coins unit_gems total_gems
                    card_grant_cents region shipping_name shipping_address user_note external_note
                    approved_at fulfilled_at rejected_at refunded_at created_at].freeze
  CARD_GRANT_FIELDS = %w[shop_item_id hcb_id email created_at closed_at].freeze
  COMMENT_FIELDS = %w[id body created_at].freeze
  BADGE_FIELDS = %w[key pinned_at created_at].freeze
  STICKER_FIELDS = %w[key created_at].freeze
  PLACED_STICKER_FIELDS = %w[user_id kind x y rotation created_at].freeze
  CATCH_FIELDS = %w[species weight_grams perfect created_at].freeze
  ARCADE_RUN_FIELDS = %w[game variant score moves won duration_ms created_at].freeze
  SHELL_FIELDS = %w[amount kind week created_at].freeze
  ENROLLMENT_FIELDS = %w[campaign_id campaign_path_id status started_at completed_at
                         reward_order_id reward_declined_at reward_review_at].freeze
  CIRCUIT_FIELDS = %w[circuit_id joined_at left_at].freeze
  NOTIFICATION_FIELDS = %w[kind title body path read_at created_at].freeze
  TBH_FIELDS = %w[bank lifetime manual_clicks prestige producers upgrades created_at updated_at].freeze
  FORMER_USERNAME_FIELDS = %w[username created_at].freeze
  SAVED_ITEM_FIELDS = %w[shop_item_id created_at].freeze
  HACKATIME_LINK_FIELDS = %w[project_id hackatime_project_name counted_seconds created_at].freeze
  ACTIVITY_DAY_FIELDS = %w[on seconds source].freeze
  VISIT_DAY_FIELDS = %w[on].freeze
  UNLOCK_FIELDS = %w[kind key created_at].freeze
  QUEST_FIELDS = %w[quest_key week_of created_at].freeze
  INVITATION_FIELDS = %w[id circuit_id inviter_id invitee_id status expires_at created_at].freeze
  ATTACHMENTS = { "User" => %w[avatar], "Project" => %w[screenshot], "Devlog" => %w[media] }.freeze

  def initialize(user)
    @user = user
  end

  def filename = "#{Keep::NAME.parameterize}-data-#{user.username.presence || user.id}-#{Date.current.iso8601}.json"

  def to_json(*) = JSON.pretty_generate(as_json)

  def as_json(*)
    {
      exported_at: Time.current.iso8601,
      account: user.attributes.slice(*USER_FIELDS),
      projects: rows(Project.including_deleted.where(user: user).order(:id), PROJECT_FIELDS),
      devlogs: rows(user.devlogs.order(:id), DEVLOG_FIELDS),
      devlog_timelapses: rows(DevlogTimelapse.where(devlog_id: user.devlogs.select(:id)).order(:id),
                              %w[devlog_id lapse_id name hackatime_project recorded_at created_at]),
      ship_notes: rows(ship_events.where.not(body: nil).order(:id), %w[id project_id body created_at]),
      ship_note_revisions: rows(ShipNoteRevision.where(project_event_id: ship_events.select(:id)).order(:id),
                                %w[project_event_id body created_at]),
      coin_history: rows(user.ledger_entries.order(:id), LEDGER_FIELDS),
      shop_orders: rows(user.shop_orders.order(:id), ORDER_FIELDS),
      card_grants: rows(CardGrant.where(user: user).order(:id), CARD_GRANT_FIELDS),
      devlog_comments: rows(user.authored_devlog_comments.order(:id), COMMENT_FIELDS + %w[devlog_id]),
      review_comments: rows(user.authored_review_comments.order(:id), COMMENT_FIELDS + %w[project_event_id]),
      profile_notes_written: rows(user.authored_profile_comments.order(:id), COMMENT_FIELDS + %w[user_id]),
      follows: user.follows.order(:id).map { { type: it.followable_type, id: it.followable_id, at: it.created_at } },
      likes: user.likes.order(:id).map { { type: it.likeable_type, id: it.likeable_id, kind: it.kind, at: it.created_at } },
      badges: rows(user.badges.order(:id), BADGE_FIELDS),
      stickers: rows(user.sticker_grants.order(:id), STICKER_FIELDS),
      guestbook_stickers_placed: rows(user.placed_guestbook_stickers.order(:id), PLACED_STICKER_FIELDS),
      fish_catches: rows(user.fish_catches.order(:id), CATCH_FIELDS),
      arcade_runs: rows(user.arcade_runs.order(:id), ARCADE_RUN_FIELDS),
      shell_history: rows(user.shell_entries.order(:id), SHELL_FIELDS),
      message_boats: rows(user.message_boats.order(:id), %w[id body area created_at expires_at removed_at]),
      message_boat_likes: rows(user.message_boat_likes.order(:id), %w[message_boat_id created_at]),
      message_boat_reports: rows(user.message_boat_reports.order(:id), %w[message_boat_id created_at]),
      campaign_enrollments: rows(user.campaign_enrollments.order(:id), ENROLLMENT_FIELDS),
      circuit_memberships: rows(user.circuit_memberships.order(:id), CIRCUIT_FIELDS),
      notifications: rows(user.notifications.order(:id).includes(:subject).select(&:showable?), NOTIFICATION_FIELDS),
      tbh_game: user.tbh_game&.attributes&.slice(*TBH_FIELDS),
      former_usernames: rows(user.former_usernames.order(:id), FORMER_USERNAME_FIELDS),
      saved_shop_items: rows(user.saved_shop_items.order(:id), SAVED_ITEM_FIELDS),
      hackatime_links: rows(HackatimeLink.where(project_id: project_ids).order(:id), HACKATIME_LINK_FIELDS),
      activity_days: rows(user.activity_days, ACTIVITY_DAY_FIELDS),
      visit_days: rows(user.visit_days.order(:on), VISIT_DAY_FIELDS),
      unlocks: rows(user.unlocks.order(:id), UNLOCK_FIELDS),
      weekly_quest_completions: rows(WeeklyQuestCompletion.where(user: user).order(:id), QUEST_FIELDS),
      quest_completions: rows(QuestCompletion.where(user: user).order(:id), %w[quest_key created_at]),
      circuit_invitations: rows(CircuitInvitation.where(inviter: user).or(CircuitInvitation.where(invitee: user)).order(:id),
                                INVITATION_FIELDS),
      files: files
    }
  end

  private

  attr_reader :user

  def rows(scope, fields) = scope.map { it.attributes.slice(*fields) }

  def project_ids = @project_ids ||= Project.including_deleted.where(user: user).ids

  def ship_events = ProjectEvent.where(kind: %i[shipped reshipped], project_id: project_ids)

  def files
    owners = { "User" => [ user.id ], "Project" => project_ids, "Devlog" => user.devlogs.ids }
    scope = ATTACHMENTS.map { |type, names| ActiveStorage::Attachment.where(record_type: type, record_id: owners[type], name: names) }
                       .reduce(:or)
    scope.includes(:blob).order(:id).map do |file|
      { "record_type" => file.record_type, "record_id" => file.record_id, "name" => file.name,
        "filename" => file.filename.to_s, "byte_size" => file.byte_size }
    end
  end
end
