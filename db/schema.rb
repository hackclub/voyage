# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_27_010100) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"
  enable_extension "pg_trgm"

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index ["blob_id"], name: "index_active_storage_attachments_on_blob_id"
    t.index ["record_type", "record_id", "name", "blob_id"], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index ["key"], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index ["blob_id", "variation_digest"], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "activity_days", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "on", null: false
    t.integer "seconds", default: 0, null: false
    t.integer "source", default: 0, null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.integer "linked_seconds"
    t.index ["user_id", "on"], name: "index_activity_days_on_user_id_and_on", unique: true
    t.index ["user_id"], name: "index_activity_days_on_user_id"
  end

  create_table "admin_actions", force: :cascade do |t|
    t.string "action", null: false
    t.integer "actor_id", null: false
    t.datetime "created_at", null: false
    t.json "details"
    t.integer "target_id", null: false
    t.string "target_type", null: false
    t.index ["actor_id", "created_at"], name: "index_admin_actions_on_actor_id_and_created_at"
    t.index ["actor_id"], name: "index_admin_actions_on_actor_id"
    t.index ["target_type", "target_id", "created_at"], name: "index_admin_actions_on_target_and_time"
    t.index ["target_type", "target_id"], name: "index_admin_actions_on_target"
  end

  create_table "announcements", force: :cascade do |t|
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.bigint "created_by_id"
    t.boolean "published", default: false, null: false
    t.datetime "published_at"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["created_by_id"], name: "index_announcements_on_created_by_id"
    t.index ["published_at"], name: "index_announcements_on_published_at"
  end

  create_table "arcade_plays", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.uuid "run_id", null: false
    t.string "game", null: false
    t.string "variant"
    t.integer "draws", default: [], null: false, array: true
    t.jsonb "moves", default: [], null: false
    t.jsonb "steps", default: [], null: false
    t.boolean "paid", default: false, null: false
    t.date "day", null: false
    t.datetime "finished_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["created_at"], name: "index_arcade_plays_on_created_at"
    t.index ["run_id"], name: "index_arcade_plays_on_run_id", unique: true
    t.index ["user_id", "game", "day"], name: "index_arcade_plays_on_user_id_and_game_and_day", where: "paid"
  end

  create_table "arcade_runs", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "game", null: false
    t.string "variant"
    t.uuid "run_id", null: false
    t.integer "score", null: false
    t.integer "moves", null: false
    t.boolean "won", null: false
    t.integer "duration_ms", null: false
    t.datetime "created_at", null: false
    t.string "outcome"
    t.integer "cleared"
    t.index ["run_id"], name: "index_arcade_runs_on_run_id", unique: true
    t.index ["user_id", "game", "score"], name: "index_arcade_runs_on_user_id_and_game_and_score"
  end

  create_table "badges", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "pinned_at"
    t.integer "user_id", null: false
    t.index ["user_id", "key"], name: "index_badges_on_user_id_and_key", unique: true
    t.index ["user_id", "pinned_at"], name: "index_badges_on_user_id_and_pinned_at"
    t.index ["user_id"], name: "index_badges_on_user_id"
  end

  create_table "campaign_enrollments", force: :cascade do |t|
    t.bigint "campaign_id", null: false
    t.bigint "campaign_path_id"
    t.datetime "completed_at"
    t.datetime "created_at", null: false
    t.datetime "reward_declined_at"
    t.bigint "reward_order_id"
    t.datetime "started_at", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "reward_review_at"
    t.index ["campaign_id", "status"], name: "index_campaign_enrollments_on_campaign_id_and_status"
    t.index ["campaign_id", "user_id"], name: "index_campaign_enrollments_on_campaign_id_and_user_id", unique: true
    t.index ["campaign_id"], name: "index_campaign_enrollments_on_campaign_id"
    t.index ["campaign_path_id"], name: "index_campaign_enrollments_on_campaign_path_id"
    t.index ["reward_order_id"], name: "index_campaign_enrollments_on_reward_order_id"
    t.index ["user_id"], name: "index_campaign_enrollments_on_user_id"
    t.index ["user_id"], name: "index_campaign_enrollments_on_user_id_active", unique: true, where: "(status = 0)"
  end

  create_table "campaign_paths", force: :cascade do |t|
    t.bigint "campaign_id", null: false
    t.datetime "created_at", null: false
    t.text "description"
    t.string "name", null: false
    t.string "npc_name"
    t.integer "position", null: false
    t.datetime "updated_at", null: false
    t.index ["campaign_id", "position"], name: "index_campaign_paths_on_campaign_id_and_position", unique: true
    t.index ["campaign_id"], name: "index_campaign_paths_on_campaign_id"
  end

  create_table "campaign_pauses", force: :cascade do |t|
    t.bigint "campaign_enrollment_id", null: false
    t.datetime "started_at", null: false
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["campaign_enrollment_id"], name: "index_campaign_pauses_on_campaign_enrollment_id"
  end

  create_table "campaign_step_actions", force: :cascade do |t|
    t.bigint "campaign_enrollment_id", null: false
    t.bigint "campaign_step_id", null: false
    t.datetime "created_at", null: false
    t.integer "kind", null: false
    t.bigint "subject_id", null: false
    t.string "subject_type", null: false
    t.index ["campaign_enrollment_id", "kind", "subject_type", "subject_id"], name: "index_campaign_step_actions_uniqueness", unique: true
    t.index ["campaign_enrollment_id"], name: "index_campaign_step_actions_on_campaign_enrollment_id"
    t.index ["campaign_step_id"], name: "index_campaign_step_actions_on_campaign_step_id"
    t.index ["subject_type", "subject_id"], name: "index_campaign_step_actions_on_subject"
  end

  create_table "campaign_step_completions", force: :cascade do |t|
    t.bigint "campaign_enrollment_id", null: false
    t.bigint "campaign_step_id", null: false
    t.datetime "created_at", null: false
    t.datetime "reward_declined_at"
    t.bigint "reward_order_id"
    t.index ["campaign_enrollment_id", "campaign_step_id"], name: "index_campaign_step_completions_uniqueness", unique: true
    t.index ["campaign_enrollment_id"], name: "index_campaign_step_completions_on_campaign_enrollment_id"
    t.index ["campaign_step_id"], name: "index_campaign_step_completions_on_campaign_step_id"
    t.index ["reward_order_id"], name: "index_campaign_step_completions_on_reward_order_id"
  end

  create_table "campaign_steps", force: :cascade do |t|
    t.bigint "campaign_id", null: false
    t.bigint "campaign_path_id"
    t.integer "coins", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "descriptor", null: false
    t.integer "gems", default: 0, null: false
    t.integer "kind", null: false
    t.text "lore_after"
    t.integer "min_hours"
    t.integer "min_members"
    t.integer "position", null: false
    t.string "prize"
    t.bigint "prize_item_id"
    t.integer "requirement", default: 1, null: false
    t.datetime "updated_at", null: false
    t.string "arcade_game"
    t.string "arcade_variant"
    t.integer "arcade_target"
    t.index ["campaign_id", "position"], name: "index_campaign_steps_on_campaign_id_and_position"
    t.index ["campaign_id"], name: "index_campaign_steps_on_campaign_id"
    t.index ["campaign_path_id"], name: "index_campaign_steps_on_campaign_path_id"
    t.index ["prize_item_id"], name: "index_campaign_steps_on_prize_item_id"
  end

  create_table "campaigns", force: :cascade do |t|
    t.string "badge_glyph"
    t.string "badge_name"
    t.integer "badge_rarity", default: 0, null: false
    t.datetime "created_at", null: false
    t.text "description", null: false
    t.integer "gem_reward", default: 0, null: false
    t.text "lore"
    t.text "lore_finish"
    t.string "npc_name"
    t.datetime "published_at"
    t.integer "region_id", null: false
    t.bigint "reward_item_id"
    t.string "reward_sticker"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.index ["region_id"], name: "index_campaigns_on_region_id", unique: true
    t.index ["reward_item_id"], name: "index_campaigns_on_reward_item_id"
  end

  create_table "card_grant_payouts", force: :cascade do |t|
    t.bigint "shop_order_id", null: false
    t.bigint "card_grant_id"
    t.bigint "amount_cents", null: false
    t.integer "status", default: 0, null: false
    t.text "error"
    t.string "claim_token"
    t.datetime "claimed_at"
    t.datetime "requested_at"
    t.bigint "amount_before_cents"
    t.datetime "sent_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["card_grant_id"], name: "index_card_grant_payouts_on_card_grant_id"
    t.index ["card_grant_id"], name: "index_card_grant_payouts_unconfirmed", unique: true, where: "(status = ANY (ARRAY[1, 4]))"
    t.index ["shop_order_id"], name: "index_card_grant_payouts_on_shop_order_id", unique: true
    t.index ["status"], name: "index_card_grant_payouts_on_status"
  end

  create_table "card_grants", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "shop_item_id", null: false
    t.string "hcb_id"
    t.string "email", null: false
    t.datetime "closed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["hcb_id"], name: "index_card_grants_on_hcb_id", unique: true
    t.index ["shop_item_id"], name: "index_card_grants_on_shop_item_id"
    t.index ["user_id", "shop_item_id"], name: "index_card_grants_open", unique: true, where: "(closed_at IS NULL)"
    t.index ["user_id"], name: "index_card_grants_on_user_id"
  end

  create_table "circuit_invitations", force: :cascade do |t|
    t.bigint "circuit_id", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.bigint "invitee_id", null: false
    t.bigint "inviter_id", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["circuit_id", "invitee_id"], name: "index_circuit_invitations_one_pending_per_invitee", unique: true, where: "(status = 0)"
    t.index ["circuit_id"], name: "index_circuit_invitations_on_circuit_id"
    t.index ["invitee_id"], name: "index_circuit_invitations_on_invitee_id"
    t.index ["inviter_id"], name: "index_circuit_invitations_on_inviter_id"
  end

  create_table "circuit_memberships", force: :cascade do |t|
    t.bigint "circuit_id", null: false
    t.datetime "created_at", null: false
    t.datetime "joined_at", null: false
    t.datetime "left_at"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["circuit_id"], name: "index_circuit_memberships_on_circuit_id"
    t.index ["user_id"], name: "index_circuit_memberships_on_user_id"
    t.index ["user_id"], name: "index_circuit_memberships_one_active_per_user", unique: true, where: "(left_at IS NULL)"
  end

  create_table "circuit_nudges", force: :cascade do |t|
    t.bigint "circuit_id", null: false
    t.bigint "sender_id", null: false
    t.bigint "recipient_id", null: false
    t.date "sent_on", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["circuit_id"], name: "index_circuit_nudges_on_circuit_id"
    t.index ["recipient_id"], name: "index_circuit_nudges_on_recipient_id"
    t.index ["sender_id", "recipient_id", "sent_on"], name: "index_circuit_nudges_one_per_pair_per_day", unique: true
  end

  create_table "circuit_week_members", force: :cascade do |t|
    t.datetime "approved_at"
    t.integer "approved_seconds", default: 0, null: false
    t.jsonb "breakdown", default: [], null: false
    t.bigint "circuit_week_id", null: false
    t.datetime "created_at", null: false
    t.datetime "left_at"
    t.datetime "logged_at"
    t.integer "logged_seconds", default: 0, null: false
    t.datetime "refreshed_at"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["circuit_week_id", "user_id"], name: "index_circuit_week_members_on_circuit_week_id_and_user_id", unique: true
    t.index ["circuit_week_id"], name: "index_circuit_week_members_on_circuit_week_id"
    t.index ["user_id"], name: "index_circuit_week_members_on_user_id"
  end

  create_table "circuit_weeks", force: :cascade do |t|
    t.bigint "circuit_id", null: false
    t.integer "coins_per_member", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "settled_at"
    t.date "starts_on", null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["circuit_id", "starts_on"], name: "index_circuit_weeks_on_circuit_id_and_starts_on", unique: true
    t.index ["circuit_id"], name: "index_circuit_weeks_on_circuit_id"
  end

  create_table "circuits", force: :cascade do |t|
    t.integer "best_streak", default: 0, null: false
    t.integer "completed_weeks_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.integer "current_streak", default: 0, null: false
    t.datetime "dissolved_at"
    t.string "join_code", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index ["join_code"], name: "index_circuits_on_join_code", unique: true
  end

  create_table "coding_days", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.date "on", null: false
    t.integer "seconds", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["on"], name: "index_coding_days_on_on"
    t.index ["user_id", "on"], name: "index_coding_days_on_user_id_and_on", unique: true
    t.index ["user_id"], name: "index_coding_days_on_user_id"
  end

  create_table "devlog_comments", force: :cascade do |t|
    t.bigint "author_id", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.bigint "devlog_id", null: false
    t.datetime "updated_at", null: false
    t.index ["author_id"], name: "index_devlog_comments_on_author_id"
    t.index ["devlog_id", "created_at"], name: "index_devlog_comments_on_devlog_id_and_created_at"
    t.index ["devlog_id"], name: "index_devlog_comments_on_devlog_id"
  end

  create_table "devlog_drafts", force: :cascade do |t|
    t.text "body"
    t.datetime "created_at", null: false
    t.string "link"
    t.bigint "project_id", null: false
    t.datetime "updated_at", null: false
    t.string "lapse_ids", default: [], null: false, array: true
    t.jsonb "lapse_kinds", default: {}, null: false
    t.index ["project_id"], name: "index_devlog_drafts_on_project_id", unique: true
  end

  create_table "devlog_timelapses", force: :cascade do |t|
    t.bigint "devlog_id", null: false
    t.string "lapse_id", null: false
    t.string "name", default: "", null: false
    t.string "hackatime_project", null: false
    t.string "playback_url"
    t.string "thumbnail_url"
    t.float "duration", default: 0.0, null: false
    t.datetime "recorded_at", null: false
    t.datetime "checked_at"
    t.datetime "unavailable_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["devlog_id"], name: "index_devlog_timelapses_on_devlog_id"
    t.index ["lapse_id"], name: "index_devlog_timelapses_on_lapse_id", unique: true
  end

  create_table "devlogs", force: :cascade do |t|
    t.text "body", null: false
    t.integer "covered_seconds", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "edited_at"
    t.string "link"
    t.integer "project_id", null: false
    t.integer "project_seconds_at"
    t.text "review_note"
    t.datetime "reviewed_at"
    t.integer "reviewer_id"
    t.integer "seconds_at", default: 0, null: false
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.integer "coins", default: 0, null: false
    t.integer "carried_seconds", default: 0, null: false
    t.index ["body"], name: "index_devlogs_on_body_trgm", opclass: :gin_trgm_ops, using: :gin
    t.index ["project_id", "created_at"], name: "index_devlogs_on_project_id_and_created_at"
    t.index ["reviewer_id"], name: "index_devlogs_on_reviewer_id"
    t.index ["status", "created_at"], name: "index_devlogs_on_status_and_created_at"
    t.index ["user_id", "created_at"], name: "index_devlogs_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_devlogs_on_user_id"
  end

  create_table "doc_images", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.datetime "updated_at", null: false
    t.index ["name"], name: "index_doc_images_on_name", unique: true
  end

  create_table "docs", force: :cascade do |t|
    t.integer "audience", default: 0, null: false
    t.text "body", null: false
    t.string "cover"
    t.datetime "created_at", null: false
    t.string "heading", null: false
    t.integer "position", default: 0, null: false
    t.boolean "public_access", default: false, null: false
    t.boolean "published", default: false, null: false
    t.string "slug", null: false
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "updated_by_id"
    t.index ["heading", "position", "title"], name: "index_docs_on_heading_and_position_and_title"
    t.index ["slug"], name: "index_docs_on_slug", unique: true
    t.index ["updated_by_id"], name: "index_docs_on_updated_by_id"
  end

  create_table "fish_catches", force: :cascade do |t|
    t.uuid "cast_id", null: false
    t.datetime "created_at", null: false
    t.boolean "perfect", default: false, null: false
    t.string "species", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.integer "weight_grams", null: false
    t.index ["cast_id"], name: "index_fish_catches_on_cast_id", unique: true
    t.index ["user_id", "species", "weight_grams"], name: "index_fish_catches_on_user_id_and_species_and_weight_grams"
  end

  create_table "flipper_features", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_flipper_features_on_key", unique: true
  end

  create_table "flipper_gates", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "feature_key", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.text "value"
    t.index ["feature_key", "key", "value"], name: "index_flipper_gates_on_feature_key_and_key_and_value", unique: true
  end

  create_table "follows", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "followable_id", null: false
    t.string "followable_type", null: false
    t.bigint "follower_id", null: false
    t.string "follower_type", null: false
    t.index ["followable_type", "followable_id"], name: "index_follows_on_followable"
    t.index ["follower_type", "follower_id", "followable_type", "followable_id"], name: "index_follows_on_follower_and_followable", unique: true
    t.index ["follower_type", "follower_id"], name: "index_follows_on_follower"
  end

  create_table "former_usernames", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.string "username", null: false
    t.index ["user_id"], name: "index_former_usernames_on_user_id", unique: true
    t.index ["username"], name: "index_former_usernames_on_username", unique: true
  end

  create_table "funnel_events", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "key", null: false
    t.jsonb "data", default: {}, null: false
    t.datetime "occurred_at", null: false
    t.index ["key", "occurred_at"], name: "index_funnel_events_on_key_and_occurred_at"
    t.index ["user_id", "key"], name: "index_funnel_events_on_user_id_and_key", unique: true
  end

  create_table "guestbook_stickers", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "kind", null: false
    t.bigint "placer_id", null: false
    t.integer "rotation", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.decimal "x", precision: 5, scale: 4, null: false
    t.decimal "y", precision: 5, scale: 4, null: false
    t.index ["placer_id"], name: "index_guestbook_stickers_on_placer_id"
    t.index ["user_id", "placer_id", "kind"], name: "index_guestbook_stickers_on_user_id_and_placer_id_and_kind", unique: true
    t.index ["user_id"], name: "index_guestbook_stickers_on_user_id"
  end

  create_table "hackatime_links", force: :cascade do |t|
    t.datetime "ai_counted_at"
    t.integer "ai_seconds"
    t.datetime "counted_at"
    t.integer "counted_seconds", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "hackatime_project_name", null: false
    t.integer "project_id", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "hackatime_project_name"], name: "index_hackatime_links_on_project_and_name", unique: true
    t.index ["project_id"], name: "index_hackatime_links_on_project_id"
  end

  create_table "hcb_connections", force: :cascade do |t|
    t.text "access_token", null: false
    t.text "refresh_token", null: false
    t.datetime "expires_at", null: false
    t.bigint "connected_by_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["connected_by_id"], name: "index_hcb_connections_on_connected_by_id"
  end

  create_table "hour_reviews", force: :cascade do |t|
    t.boolean "ai_reduced", default: true, null: false
    t.integer "ai_seconds", default: 0, null: false
    t.string "airtable_record_id"
    t.text "alternate_tracking"
    t.integer "approved_seconds", default: 0, null: false
    t.integer "computed_seconds", default: 0, null: false
    t.datetime "corrected_at"
    t.bigint "corrected_by_id"
    t.text "correction_reason"
    t.datetime "created_at", null: false
    t.datetime "exported_at"
    t.text "justification"
    t.integer "project_id", null: false
    t.datetime "reverted_at"
    t.bigint "reverted_by_id"
    t.integer "reviewer_id"
    t.bigint "ship_snapshot_id"
    t.text "technical_features"
    t.integer "tracked_seconds", default: 0, null: false
    t.datetime "unified_submitted_at"
    t.bigint "unified_submitted_by_id"
    t.datetime "updated_at", null: false
    t.integer "art_seconds", default: 0, null: false
    t.index ["project_id", "created_at"], name: "index_hour_reviews_on_project_id_and_created_at"
    t.index ["project_id"], name: "index_hour_reviews_on_project_id"
    t.index ["reviewer_id"], name: "index_hour_reviews_on_reviewer_id"
    t.index ["ship_snapshot_id"], name: "index_hour_reviews_on_ship_snapshot_id"
  end

  create_table "lapse_classifications", force: :cascade do |t|
    t.bigint "project_id", null: false
    t.bigint "classified_by_id"
    t.string "lapse_id", null: false
    t.integer "kind", null: false
    t.integer "duration_seconds", default: 0, null: false
    t.datetime "recorded_at", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["classified_by_id"], name: "index_lapse_classifications_on_classified_by_id"
    t.index ["project_id", "lapse_id"], name: "index_lapse_classifications_on_project_id_and_lapse_id", unique: true
    t.index ["project_id", "recorded_at"], name: "index_lapse_classifications_on_project_id_and_recorded_at"
  end

  create_table "ledger_entries", force: :cascade do |t|
    t.integer "actor_id"
    t.integer "coins", default: 0, null: false
    t.datetime "created_at", null: false
    t.integer "gems", default: 0, null: false
    t.integer "generation", default: 0, null: false
    t.integer "kind", null: false
    t.text "reason"
    t.integer "source_id"
    t.string "source_type"
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.integer "xp", default: 0, null: false
    t.index ["actor_id"], name: "index_ledger_entries_on_actor_id"
    t.index ["created_at", "id"], name: "index_ledger_entries_on_created_at_and_id"
    t.index ["source_type", "source_id"], name: "index_awards_on_source"
    t.index ["user_id", "created_at"], name: "index_ledger_entries_on_user_id_and_created_at"
    t.index ["user_id", "kind", "source_type", "source_id", "generation"], name: "index_awards_on_user_kind_source_and_generation", unique: true, nulls_not_distinct: true
    t.index ["user_id"], name: "index_ledger_entries_on_user_id"
  end

  create_table "likes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "likeable_id", null: false
    t.string "likeable_type", null: false
    t.bigint "liker_id", null: false
    t.string "liker_type", null: false
    t.integer "kind", default: 0, null: false
    t.index ["likeable_type", "likeable_id"], name: "index_likes_on_likeable"
    t.index ["liker_type", "liker_id", "likeable_type", "likeable_id"], name: "index_likes_on_liker_and_likeable", unique: true
    t.index ["liker_type", "liker_id"], name: "index_likes_on_liker"
  end

  create_table "loops_events", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.jsonb "data", default: {}, null: false
    t.string "key", null: false
    t.datetime "occurred_at", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.datetime "pushed_at"
    t.index ["user_id", "key", "occurred_at"], name: "index_loops_events_on_user_id_and_key_and_occurred_at", unique: true
  end

  create_table "map_chat_messages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "body", limit: 60, null: false
    t.string "shown", default: [], null: false, array: true
    t.datetime "started_at", null: false
    t.datetime "ended_at", null: false
    t.index ["ended_at"], name: "index_map_chat_messages_on_ended_at"
    t.index ["user_id", "started_at"], name: "index_map_chat_messages_on_user_id_and_started_at"
  end

  create_table "mentions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "mentionable_id", null: false
    t.string "mentionable_type", null: false
    t.bigint "mentioner_id", null: false
    t.string "mentioner_type", null: false
    t.index ["mentionable_type", "mentionable_id"], name: "index_mentions_on_mentionable"
    t.index ["mentioner_type", "mentioner_id", "mentionable_type", "mentionable_id"], name: "index_mentions_on_mentioner_and_mentionable", unique: true
    t.index ["mentioner_type", "mentioner_id"], name: "index_mentions_on_mentioner"
  end

  create_table "message_boat_likes", force: :cascade do |t|
    t.bigint "message_boat_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.index ["message_boat_id", "user_id"], name: "index_message_boat_likes_on_message_boat_id_and_user_id", unique: true
    t.index ["message_boat_id"], name: "index_message_boat_likes_on_message_boat_id"
    t.index ["user_id"], name: "index_message_boat_likes_on_user_id"
  end

  create_table "message_boat_reports", force: :cascade do |t|
    t.bigint "message_boat_id", null: false
    t.bigint "user_id", null: false
    t.datetime "created_at", null: false
    t.index ["message_boat_id", "user_id"], name: "index_message_boat_reports_on_message_boat_id_and_user_id", unique: true
    t.index ["message_boat_id"], name: "index_message_boat_reports_on_message_boat_id"
    t.index ["user_id"], name: "index_message_boat_reports_on_user_id"
  end

  create_table "message_boats", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "body", null: false
    t.string "area", null: false
    t.datetime "expires_at", null: false
    t.datetime "removed_at"
    t.bigint "removed_by_id"
    t.integer "likes_count", default: 0, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["area", "expires_at"], name: "index_message_boats_on_area_and_expires_at"
    t.index ["removed_by_id"], name: "index_message_boats_on_removed_by_id"
    t.index ["user_id"], name: "index_message_boats_on_user_id"
  end

  create_table "notifications", force: :cascade do |t|
    t.string "body"
    t.datetime "created_at", null: false
    t.integer "kind", null: false
    t.string "path", null: false
    t.jsonb "payload", default: {}, null: false
    t.datetime "read_at"
    t.bigint "subject_id"
    t.string "subject_type"
    t.string "title", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["subject_type", "subject_id"], name: "index_notifications_on_subject"
    t.index ["user_id", "created_at"], name: "index_notifications_on_user_id_and_created_at"
    t.index ["user_id", "read_at"], name: "index_notifications_on_user_id_and_read_at"
    t.index ["user_id"], name: "index_notifications_on_user_id"
  end

  create_table "page_activities", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.datetime "bucket_at", null: false
    t.string "page", null: false
    t.integer "seconds", default: 0, null: false
    t.index ["bucket_at"], name: "index_page_activities_on_bucket_at"
    t.index ["user_id", "bucket_at", "page"], name: "index_page_activities_on_user_id_and_bucket_at_and_page", unique: true
  end

  create_table "profile_comments", force: :cascade do |t|
    t.integer "author_id", null: false
    t.text "body", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index ["author_id"], name: "index_profile_comments_on_author_id"
    t.index ["user_id", "created_at"], name: "index_profile_comments_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_profile_comments_on_user_id"
  end

  create_table "project_assignments", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "project_id", null: false
    t.bigint "reviewer_id", null: false
    t.datetime "updated_at", null: false
    t.index ["project_id", "reviewer_id"], name: "index_project_assignments_on_project_id_and_reviewer_id", unique: true
    t.index ["project_id"], name: "index_project_assignments_on_project_id"
    t.index ["reviewer_id"], name: "index_project_assignments_on_reviewer_id"
  end

  create_table "project_check_runs", force: :cascade do |t|
    t.string "commit_sha"
    t.datetime "created_at", null: false
    t.string "demo_url"
    t.text "error"
    t.datetime "finished_at"
    t.datetime "overridden_at"
    t.bigint "overridden_by_id"
    t.string "overridden_keys", default: [], null: false, array: true
    t.text "override_reason"
    t.bigint "project_id", null: false
    t.string "repo_url"
    t.jsonb "results", default: [], null: false
    t.bigint "ship_snapshot_id"
    t.datetime "started_at"
    t.integer "status", default: 0, null: false
    t.datetime "updated_at", null: false
    t.jsonb "reviewer_results", default: [], null: false
    t.integer "reviewer_status"
    t.index ["project_id", "created_at"], name: "index_project_check_runs_on_project_id_and_created_at"
    t.index ["ship_snapshot_id"], name: "index_project_check_runs_on_ship_snapshot_id", unique: true
  end

  create_table "project_events", force: :cascade do |t|
    t.integer "actor_id"
    t.text "body"
    t.datetime "created_at", null: false
    t.json "details"
    t.integer "kind", null: false
    t.integer "project_id", null: false
    t.integer "visibility", default: 0, null: false
    t.index ["actor_id", "kind"], name: "index_project_events_on_actor_id_and_kind"
    t.index ["actor_id"], name: "index_project_events_on_actor_id"
    t.index ["project_id", "created_at"], name: "index_project_events_on_project_id_and_created_at"
    t.index ["project_id"], name: "index_project_events_on_project_id"
  end

  create_table "projects", force: :cascade do |t|
    t.bigint "claimed_by_id"
    t.datetime "claimed_until"
    t.datetime "created_at", null: false
    t.datetime "deleted_at"
    t.string "demo_url"
    t.text "description", null: false
    t.string "elsewhere_programs"
    t.datetime "flagged_at"
    t.string "fraud_project_id"
    t.boolean "high_quality", default: false, null: false
    t.datetime "integrity_checked_at"
    t.text "integrity_reason"
    t.integer "integrity_status", default: 0, null: false
    t.integer "integrity_trust_score"
    t.boolean "min_hours_waived", default: false, null: false
    t.string "outcome_seen_key"
    t.string "platforms", default: [], null: false, array: true
    t.integer "project_type"
    t.datetime "released_at"
    t.string "repo_url"
    t.string "share_card_digest"
    t.datetime "shipped_at"
    t.integer "status", default: 0, null: false
    t.boolean "submitted_elsewhere"
    t.string "title", null: false
    t.boolean "tutorial", default: false, null: false
    t.string "tutorial_links", default: [], null: false, array: true
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.integer "integrity_deflate_seconds"
    t.datetime "permanently_rejected_at"
    t.integer "lowest_trust_score"
    t.index ["claimed_by_id"], name: "index_projects_on_claimed_by_id"
    t.index ["deleted_at", "status"], name: "index_projects_on_deleted_at_and_status"
    t.index ["fraud_project_id"], name: "index_projects_on_fraud_project_id", unique: true
    t.index ["integrity_status"], name: "index_projects_on_integrity_status"
    t.index ["platforms"], name: "index_projects_on_platforms", using: :gin
    t.index ["project_type"], name: "index_projects_on_project_type"
    t.index ["status", "created_at"], name: "index_kept_projects_on_status_and_created_at", where: "(deleted_at IS NULL)"
    t.index ["status", "flagged_at"], name: "index_projects_on_status_and_flagged_at"
    t.index ["status", "shipped_at"], name: "index_projects_on_status_and_shipped_at"
    t.index ["title"], name: "index_projects_on_title_trgm", opclass: :gin_trgm_ops, using: :gin
    t.index ["user_id", "created_at"], name: "index_projects_on_user_id_and_created_at"
    t.index ["user_id"], name: "index_projects_on_user_id"
  end

  create_table "quest_completions", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.string "quest_key", null: false
    t.datetime "created_at", null: false
    t.index ["user_id", "quest_key"], name: "index_quest_completions_on_user_id_and_quest_key", unique: true
  end

  create_table "rainbows", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "slot"
    t.datetime "updated_at", null: false
    t.index ["slot"], name: "index_rainbows_on_slot", unique: true
  end

  create_table "review_comments", force: :cascade do |t|
    t.bigint "project_event_id", null: false
    t.bigint "author_id", null: false
    t.text "body", null: false
    t.datetime "dismissed_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["author_id"], name: "index_review_comments_on_author_id"
    t.index ["project_event_id", "created_at"], name: "index_review_comments_on_project_event_id_and_created_at"
  end

  create_table "review_payouts", force: :cascade do |t|
    t.bigint "reviewer_id", null: false
    t.bigint "project_id", null: false
    t.bigint "project_event_id", null: false
    t.bigint "ship_snapshot_id"
    t.bigint "hour_review_id"
    t.integer "verdict", null: false
    t.integer "devlog_count", default: 0, null: false
    t.integer "seconds", default: 0, null: false
    t.boolean "base_only", default: false, null: false
    t.integer "cents", null: false
    t.datetime "released_at"
    t.integer "spot_check", default: 0, null: false
    t.bigint "spot_checked_by_id"
    t.datetime "spot_checked_at"
    t.datetime "voided_at"
    t.string "void_reason"
    t.datetime "paid_at"
    t.bigint "paid_by_id"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["hour_review_id"], name: "index_review_payouts_on_hour_review_id"
    t.index ["paid_by_id"], name: "index_review_payouts_on_paid_by_id"
    t.index ["project_event_id"], name: "index_review_payouts_on_project_event_id", unique: true
    t.index ["project_id"], name: "index_review_payouts_on_project_id"
    t.index ["reviewer_id", "paid_at"], name: "index_review_payouts_on_reviewer_id_and_paid_at"
    t.index ["reviewer_id"], name: "index_review_payouts_on_reviewer_id"
    t.index ["ship_snapshot_id"], name: "index_review_payouts_on_ship_snapshot_id"
    t.index ["spot_checked_by_id"], name: "index_review_payouts_on_spot_checked_by_id"
  end

  create_table "review_returns", force: :cascade do |t|
    t.text "corrected_justification"
    t.datetime "created_at", null: false
    t.bigint "hour_review_id", null: false
    t.text "reason", null: false
    t.bigint "requested_by_id", null: false
    t.datetime "resolved_at"
    t.datetime "updated_at", null: false
    t.index ["hour_review_id"], name: "index_review_returns_on_hour_review_id"
    t.index ["hour_review_id"], name: "index_review_returns_one_open_per_review", unique: true, where: "(resolved_at IS NULL)"
    t.index ["requested_by_id"], name: "index_review_returns_on_requested_by_id"
  end

  create_table "review_skips", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "project_id", null: false
    t.datetime "skipped_until", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["project_id"], name: "index_review_skips_on_project_id"
    t.index ["user_id", "project_id"], name: "index_review_skips_on_user_id_and_project_id", unique: true
  end

  create_table "rsvps", force: :cascade do |t|
    t.jsonb "avatar_parts", default: {}, null: false
    t.datetime "created_at", null: false
    t.string "email", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_rsvps_on_email", unique: true
  end

  create_table "saved_shop_items", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "shop_item_id", null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["shop_item_id"], name: "index_saved_shop_items_on_shop_item_id"
    t.index ["user_id", "shop_item_id"], name: "index_saved_shop_items_on_user_id_and_shop_item_id", unique: true
  end

  create_table "settings", force: :cascade do |t|
    t.integer "circuit_coins_per_member", default: 5, null: false
    t.integer "circuit_threshold_seconds", default: 18000, null: false
    t.datetime "created_at", null: false
    t.date "default_hackatime_start_on"
    t.integer "devlog_interval_seconds", default: 28800, null: false
    t.string "launch_stage", default: "live", null: false
    t.string "locked_message"
    t.string "map_weather"
    t.date "program_ends_on"
    t.boolean "project_checks_blocking", default: true, null: false
    t.integer "singleton", default: 0, null: false
    t.integer "slack_messages_since_drop", default: 0, null: false
    t.integer "slack_messages_until_drop", default: 300, null: false
    t.integer "streak_threshold_seconds", default: 900, null: false
    t.boolean "submissions_locked", default: false, null: false
    t.datetime "updated_at", null: false
    t.boolean "map_cursors_enabled", default: true, null: false
    t.index ["singleton"], name: "index_settings_on_singleton", unique: true
  end

  create_table "shell_entries", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.integer "amount", null: false
    t.integer "kind", null: false
    t.string "source_type"
    t.bigint "source_id"
    t.date "week", null: false
    t.datetime "created_at", null: false
    t.index ["source_type", "source_id"], name: "index_shell_entries_on_message_boat_source", unique: true, where: "(kind = 1)"
    t.index ["source_type", "source_id"], name: "index_shell_entries_on_reward_source", unique: true, where: "(kind = 0)"
    t.index ["user_id", "week"], name: "index_shell_entries_on_user_id_and_week"
  end

  create_table "ship_note_revisions", force: :cascade do |t|
    t.bigint "project_event_id", null: false
    t.text "body", default: "", null: false
    t.datetime "created_at", null: false
    t.index ["project_event_id"], name: "index_ship_note_revisions_on_project_event_id"
  end

  create_table "ship_snapshots", force: :cascade do |t|
    t.integer "ai_seconds"
    t.date "counting_start_on"
    t.datetime "created_at", null: false
    t.datetime "decided_at"
    t.string "demo_url"
    t.text "description"
    t.text "fetch_error"
    t.datetime "fetched_at"
    t.jsonb "links", default: [], null: false
    t.integer "project_id", null: false
    t.string "repo_url"
    t.string "title"
    t.integer "tracked_seconds", default: 0, null: false
    t.datetime "updated_at", null: false
    t.integer "verdict", default: 0, null: false
    t.datetime "window_end_at", null: false
    t.datetime "window_start_at", null: false
    t.integer "art_seconds"
    t.integer "lapse_seconds"
    t.integer "art_overlap_seconds"
    t.bigint "campaign_enrollment_id"
    t.index ["campaign_enrollment_id"], name: "index_ship_snapshots_on_campaign_enrollment_id"
    t.index ["project_id", "created_at"], name: "index_ship_snapshots_on_project_id_and_created_at"
    t.index ["verdict", "project_id"], name: "index_ship_snapshots_on_verdict_and_project_id"
  end

  create_table "shop_item_options", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.integer "position", default: 0, null: false
    t.bigint "shop_item_id", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_item_id"], name: "index_shop_item_options_on_shop_item_id"
  end

  create_table "shop_item_regions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "hours", null: false
    t.integer "region", null: false
    t.bigint "shop_item_id", null: false
    t.string "unavailable_reason"
    t.datetime "updated_at", null: false
    t.index ["shop_item_id", "region"], name: "index_shop_item_regions_on_shop_item_id_and_region", unique: true
    t.index ["shop_item_id"], name: "index_shop_item_regions_on_shop_item_id"
  end

  create_table "shop_item_sources", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "region", null: false
    t.bigint "shop_item_id", null: false
    t.datetime "updated_at", null: false
    t.string "url", null: false
    t.string "vendor", null: false
    t.index ["shop_item_id"], name: "index_shop_item_sources_on_shop_item_id"
  end

  create_table "shop_item_versions", force: :cascade do |t|
    t.bigint "actor_id"
    t.datetime "created_at", null: false
    t.jsonb "diff", default: {}, null: false
    t.bigint "shop_item_id", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_shop_item_versions_on_actor_id"
    t.index ["shop_item_id"], name: "index_shop_item_versions_on_shop_item_id"
  end

  create_table "shop_items", force: :cascade do |t|
    t.boolean "auto_approve", default: false, null: false
    t.datetime "created_at", null: false
    t.datetime "deleted_at"
    t.text "description"
    t.boolean "featured", default: false, null: false
    t.text "fulfilment_instructions"
    t.integer "gem_cost", default: 0, null: false
    t.string "image_url"
    t.integer "kind", default: 0, null: false
    t.string "name", null: false
    t.integer "status", default: 0, null: false
    t.integer "stock"
    t.integer "tier", default: 0, null: false
    t.boolean "tutorial_reward", default: false, null: false
    t.datetime "updated_at", null: false
    t.integer "card_grant_cents"
    t.string "merchant_ids", default: [], null: false, array: true
    t.boolean "pre_authorization_required", default: false, null: false
    t.index ["deleted_at"], name: "index_shop_items_on_deleted_at", where: "(deleted_at IS NOT NULL)"
    t.index ["featured"], name: "index_shop_items_on_featured", where: "featured"
  end

  create_table "shop_option_values", force: :cascade do |t|
    t.boolean "available", default: true, null: false
    t.datetime "created_at", null: false
    t.string "label", null: false
    t.integer "position", default: 0, null: false
    t.bigint "shop_item_option_id", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_item_option_id"], name: "index_shop_option_values_on_shop_item_option_id"
  end

  create_table "shop_orders", force: :cascade do |t|
    t.text "admin_note"
    t.datetime "approved_at"
    t.bigint "approved_by_id"
    t.datetime "cancelled_at"
    t.boolean "coins_kept", default: false, null: false
    t.datetime "created_at", null: false
    t.text "external_note"
    t.datetime "fulfilled_at"
    t.bigint "fulfilled_by_id"
    t.datetime "held_at"
    t.bigint "held_by_id"
    t.string "hold_reason"
    t.string "item_name", null: false
    t.jsonb "option_values", default: [], null: false
    t.integer "quantity", default: 1, null: false
    t.datetime "refunded_at"
    t.bigint "refunded_by_id"
    t.integer "region", null: false
    t.datetime "rejected_at"
    t.bigint "rejected_by_id"
    t.datetime "released_at"
    t.text "shipping_address"
    t.string "shipping_name"
    t.bigint "shop_item_id", null: false
    t.integer "status", default: 0, null: false
    t.integer "stock_taken", default: 0, null: false
    t.integer "total_coins", null: false
    t.integer "total_gems", default: 0, null: false
    t.integer "unit_coins", null: false
    t.integer "unit_gems", default: 0, null: false
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.text "user_note"
    t.integer "card_grant_cents"
    t.index ["approved_by_id"], name: "index_shop_orders_on_approved_by_id"
    t.index ["fulfilled_by_id"], name: "index_shop_orders_on_fulfilled_by_id"
    t.index ["held_by_id"], name: "index_shop_orders_on_held_by_id"
    t.index ["item_name"], name: "index_shop_orders_on_item_name_trgm", opclass: :gin_trgm_ops, using: :gin
    t.index ["refunded_by_id"], name: "index_shop_orders_on_refunded_by_id"
    t.index ["rejected_by_id"], name: "index_shop_orders_on_rejected_by_id"
    t.index ["shop_item_id"], name: "index_shop_orders_on_shop_item_id"
    t.index ["status"], name: "index_shop_orders_on_status"
    t.index ["user_id"], name: "index_shop_orders_on_user_id"
  end

  create_table "shop_sales", force: :cascade do |t|
    t.integer "coins", null: false
    t.datetime "created_at", null: false
    t.boolean "enabled", default: true, null: false
    t.datetime "ends_at", null: false
    t.string "label"
    t.bigint "shop_item_id", null: false
    t.datetime "starts_at", null: false
    t.datetime "updated_at", null: false
    t.index ["shop_item_id"], name: "index_shop_sales_on_shop_item_id"
  end

  create_table "signup_step_counts", force: :cascade do |t|
    t.date "on", null: false
    t.string "key", null: false
    t.string "utm_source", default: "", null: false
    t.integer "visitors", default: 0, null: false
    t.index ["on", "key", "utm_source"], name: "index_signup_step_counts_on_on_and_key_and_utm_source", unique: true
  end

  create_table "slack_drops", force: :cascade do |t|
    t.string "channel_id", null: false
    t.datetime "claimed_at"
    t.bigint "claimed_by_id"
    t.integer "coins", null: false
    t.datetime "created_at", null: false
    t.integer "kind", null: false
    t.string "message_ts"
    t.bigint "slack_huddle_id"
    t.text "text"
    t.string "thread_ts"
    t.datetime "updated_at", null: false
    t.index ["claimed_by_id"], name: "index_slack_drops_on_claimed_by_id"
    t.index ["slack_huddle_id"], name: "index_slack_drops_on_slack_huddle_id"
  end

  create_table "slack_huddles", force: :cascade do |t|
    t.string "channel_id", null: false
    t.datetime "created_at", null: false
    t.datetime "ended_at"
    t.datetime "next_drop_at"
    t.jsonb "participants", default: {}, null: false
    t.string "room_id", null: false
    t.string "thread_ts", null: false
    t.datetime "updated_at", null: false
    t.index ["room_id"], name: "index_slack_huddles_on_room_id", unique: true
  end

  create_table "solid_queue_batch_executions", force: :cascade do |t|
    t.bigint "batch_id", null: false
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.index ["batch_id"], name: "index_solid_queue_batch_executions_on_batch_id"
    t.index ["job_id"], name: "index_solid_queue_batch_executions_on_job_id", unique: true
  end

  create_table "solid_queue_batches", force: :cascade do |t|
    t.string "active_job_batch_id"
    t.integer "completed_jobs", default: 0, null: false
    t.datetime "created_at", null: false
    t.string "description"
    t.datetime "enqueued_at"
    t.datetime "failed_at"
    t.integer "failed_jobs", default: 0, null: false
    t.datetime "finished_at"
    t.text "metadata"
    t.text "on_failure"
    t.text "on_finish"
    t.text "on_success"
    t.integer "total_jobs", default: 0, null: false
    t.datetime "updated_at", null: false
    t.index ["active_job_batch_id"], name: "index_solid_queue_batches_on_active_job_batch_id", unique: true
    t.index ["finished_at"], name: "index_solid_queue_batches_on_finished_at"
  end

  create_table "solid_queue_blocked_executions", force: :cascade do |t|
    t.string "concurrency_key", null: false
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["concurrency_key", "priority", "job_id"], name: "index_solid_queue_blocked_executions_for_release"
    t.index ["expires_at", "concurrency_key"], name: "index_solid_queue_blocked_executions_for_maintenance"
    t.index ["job_id"], name: "index_solid_queue_blocked_executions_on_job_id", unique: true
  end

  create_table "solid_queue_claimed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.bigint "process_id"
    t.index ["job_id"], name: "index_solid_queue_claimed_executions_on_job_id", unique: true
    t.index ["process_id", "job_id"], name: "index_solid_queue_claimed_executions_on_process_id_and_job_id"
  end

  create_table "solid_queue_failed_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.text "error"
    t.bigint "job_id", null: false
    t.index ["job_id"], name: "index_solid_queue_failed_executions_on_job_id", unique: true
  end

  create_table "solid_queue_jobs", force: :cascade do |t|
    t.string "active_job_id"
    t.text "arguments"
    t.bigint "batch_id"
    t.string "class_name", null: false
    t.string "concurrency_key"
    t.datetime "created_at", null: false
    t.datetime "finished_at"
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at"
    t.datetime "updated_at", null: false
    t.index ["active_job_id"], name: "index_solid_queue_jobs_on_active_job_id"
    t.index ["batch_id"], name: "index_solid_queue_jobs_on_batch_id"
    t.index ["class_name"], name: "index_solid_queue_jobs_on_class_name"
    t.index ["finished_at"], name: "index_solid_queue_jobs_on_finished_at"
    t.index ["queue_name", "finished_at"], name: "index_solid_queue_jobs_for_filtering"
    t.index ["scheduled_at", "finished_at"], name: "index_solid_queue_jobs_for_alerting"
  end

  create_table "solid_queue_pauses", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "queue_name", null: false
    t.index ["queue_name"], name: "index_solid_queue_pauses_on_queue_name", unique: true
  end

  create_table "solid_queue_processes", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "hostname"
    t.string "kind", null: false
    t.datetime "last_heartbeat_at", null: false
    t.text "metadata"
    t.string "name", null: false
    t.integer "pid", null: false
    t.bigint "supervisor_id"
    t.index ["last_heartbeat_at"], name: "index_solid_queue_processes_on_last_heartbeat_at"
    t.index ["name", "supervisor_id"], name: "index_solid_queue_processes_on_name_and_supervisor_id", unique: true
    t.index ["supervisor_id"], name: "index_solid_queue_processes_on_supervisor_id"
  end

  create_table "solid_queue_ready_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.index ["job_id"], name: "index_solid_queue_ready_executions_on_job_id", unique: true
    t.index ["priority", "job_id"], name: "index_solid_queue_poll_all"
    t.index ["queue_name", "priority", "job_id"], name: "index_solid_queue_poll_by_queue"
  end

  create_table "solid_queue_recurring_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.datetime "run_at", null: false
    t.string "task_key", null: false
    t.index ["job_id"], name: "index_solid_queue_recurring_executions_on_job_id", unique: true
    t.index ["task_key", "run_at"], name: "index_solid_queue_recurring_executions_on_task_key_and_run_at", unique: true
  end

  create_table "solid_queue_recurring_tasks", force: :cascade do |t|
    t.text "arguments"
    t.string "class_name"
    t.string "command", limit: 2048
    t.datetime "created_at", null: false
    t.text "description"
    t.string "key", null: false
    t.integer "priority", default: 0
    t.string "queue_name"
    t.string "schedule", null: false
    t.boolean "static", default: true, null: false
    t.datetime "updated_at", null: false
    t.index ["key"], name: "index_solid_queue_recurring_tasks_on_key", unique: true
    t.index ["static"], name: "index_solid_queue_recurring_tasks_on_static"
  end

  create_table "solid_queue_scheduled_executions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "job_id", null: false
    t.integer "priority", default: 0, null: false
    t.string "queue_name", null: false
    t.datetime "scheduled_at", null: false
    t.index ["job_id"], name: "index_solid_queue_scheduled_executions_on_job_id", unique: true
    t.index ["scheduled_at", "priority", "job_id"], name: "index_solid_queue_dispatch_all"
  end

  create_table "solid_queue_semaphores", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "expires_at", null: false
    t.string "key", null: false
    t.datetime "updated_at", null: false
    t.integer "value", default: 1, null: false
    t.index ["expires_at"], name: "index_solid_queue_semaphores_on_expires_at"
    t.index ["key", "value"], name: "index_solid_queue_semaphores_on_key_and_value"
    t.index ["key"], name: "index_solid_queue_semaphores_on_key", unique: true
  end

  create_table "staff_messages", force: :cascade do |t|
    t.bigint "user_id", null: false
    t.bigint "author_id"
    t.text "body", null: false
    t.boolean "reply", default: false, null: false
    t.datetime "read_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["author_id"], name: "index_staff_messages_on_author_id"
    t.index ["reply", "read_at"], name: "index_staff_messages_on_reply_and_read_at"
    t.index ["user_id"], name: "index_staff_messages_on_user_id"
  end

  create_table "sticker_grants", force: :cascade do |t|
    t.bigint "actor_id"
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.bigint "source_id"
    t.string "source_type"
    t.datetime "updated_at", null: false
    t.bigint "user_id", null: false
    t.index ["actor_id"], name: "index_sticker_grants_on_actor_id"
    t.index ["source_type", "source_id"], name: "index_sticker_grants_on_source"
    t.index ["user_id", "key"], name: "index_sticker_grants_on_user_id_and_key", unique: true
    t.index ["user_id"], name: "index_sticker_grants_on_user_id"
  end

  create_table "tbh_games", force: :cascade do |t|
    t.float "bank", default: 0.0, null: false
    t.datetime "created_at", null: false
    t.float "lifetime", default: 0.0, null: false
    t.bigint "manual_clicks", default: 0, null: false
    t.integer "prestige", default: 0, null: false
    t.jsonb "producers", default: {}, null: false
    t.datetime "synced_at"
    t.datetime "updated_at", null: false
    t.jsonb "upgrades", default: [], null: false
    t.bigint "user_id", null: false
    t.datetime "clicks_claimed_at"
    t.index ["lifetime"], name: "index_tbh_games_on_lifetime", order: :desc
    t.index ["user_id"], name: "index_tbh_games_on_user_id", unique: true
  end

  create_table "unlocks", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "key", null: false
    t.integer "kind", null: false
    t.bigint "source_id"
    t.string "source_type"
    t.bigint "user_id", null: false
    t.index ["source_type", "source_id"], name: "index_unlocks_on_source"
    t.index ["user_id", "kind", "key"], name: "index_unlocks_on_user_id_and_kind_and_key", unique: true
    t.index ["user_id"], name: "index_unlocks_on_user_id"
  end

  create_table "users", force: :cascade do |t|
    t.string "address_first_name"
    t.string "address_last_name"
    t.string "address_line_1"
    t.string "address_line_2"
    t.boolean "aged_out", default: false, null: false
    t.string "airtable_digest"
    t.datetime "airtable_synced_at"
    t.datetime "announcements_read_at"
    t.jsonb "avatar_parts", default: {}, null: false
    t.string "avatar_url"
    t.text "bio"
    t.date "birthday"
    t.string "card_color", default: "sky", null: false
    t.string "city"
    t.string "country"
    t.datetime "created_at", null: false
    t.datetime "devlog_tour_seen_at"
    t.string "email"
    t.string "experience_level"
    t.string "first_name"
    t.string "guild"
    t.text "hackatime_access_token"
    t.datetime "hackatime_ban_overridden_at"
    t.datetime "hackatime_connected_at"
    t.datetime "hackatime_nudged_at"
    t.text "hackatime_refresh_token"
    t.date "hackatime_start_on"
    t.datetime "hackatime_token_expires_at"
    t.datetime "hackatime_trust_checked_at"
    t.string "hackatime_trust_level"
    t.string "hackatime_user_id"
    t.string "hackatime_username"
    t.text "hca_access_token"
    t.string "hca_id", null: false
    t.datetime "island_tour_seen_at"
    t.text "lapse_access_token"
    t.string "lapse_handle"
    t.datetime "lapse_token_expires_at"
    t.string "lapse_user_id"
    t.string "last_name"
    t.boolean "last_name_override", default: false, null: false
    t.integer "longest_streak_days", default: 0, null: false
    t.integer "message_boats_owned", default: 0, null: false
    t.json "muted_notices", default: [], null: false
    t.string "name"
    t.datetime "onboarded_at"
    t.datetime "onboarding_skipped_at"
    t.integer "onboarding_step", default: 0, null: false
    t.string "phone"
    t.string "portrait"
    t.string "postal_code"
    t.string "profile_frame"
    t.bigint "referrer_id"
    t.integer "role", default: 0, null: false
    t.string "share_card_digest"
    t.boolean "ship_override", default: false, null: false
    t.string "shop_region"
    t.datetime "shopkeeper_met_at"
    t.string "sigil", null: false
    t.datetime "slack_checked_at"
    t.datetime "slack_drops_disabled_at"
    t.string "slack_id"
    t.datetime "slack_join_refused_at"
    t.text "slack_user_token"
    t.text "staff_note"
    t.string "state"
    t.datetime "streak_computed_at"
    t.integer "streak_days", default: 0, null: false
    t.integer "streak_freezes", default: 0, null: false
    t.datetime "suspended_at"
    t.text "suspension_reason"
    t.string "tagline"
    t.string "time_zone"
    t.datetime "tour_seen_at"
    t.datetime "tutorial_reward_declined_at"
    t.datetime "updated_at", null: false
    t.string "username"
    t.datetime "verification_checked_at"
    t.string "verification_status"
    t.datetime "win_back_messaged_at"
    t.boolean "ysws_eligible", default: false, null: false
    t.integer "session_version", default: 0, null: false
    t.string "utm_source"
    t.string "utm_medium"
    t.string "utm_campaign"
    t.string "utm_term"
    t.string "utm_content"
    t.string "muted_notification_kinds", default: [], null: false, array: true
    t.string "fishing_rod"
    t.string "fishing_bait"
    t.datetime "username_changed_at"
    t.string "api_key_digest"
    t.datetime "api_key_created_at"
    t.integer "streak_freezes_awarded", default: 0, null: false
    t.date "streak_freezes_awarded_on"
    t.boolean "leaderboard_hidden", default: false, null: false
    t.index "lower((username)::text) text_pattern_ops", name: "index_users_on_lower_username_pattern"
    t.index ["api_key_digest"], name: "index_users_on_api_key_digest", unique: true, where: "(api_key_digest IS NOT NULL)"
    t.index ["email"], name: "index_users_on_email"
    t.index ["hackatime_user_id"], name: "index_users_on_hackatime_user_id", unique: true, where: "(hackatime_user_id IS NOT NULL)"
    t.index ["hca_id"], name: "index_users_on_hca_id", unique: true
    t.index ["lapse_user_id"], name: "index_users_on_lapse_user_id", unique: true, where: "(lapse_user_id IS NOT NULL)"
    t.index ["name"], name: "index_users_on_name_trgm", opclass: :gin_trgm_ops, using: :gin
    t.index ["onboarding_step"], name: "index_users_on_onboarding_step"
    t.index ["referrer_id"], name: "index_users_on_referrer_id"
    t.index ["role"], name: "index_users_on_role"
    t.index ["slack_id"], name: "index_users_on_slack_id", unique: true, where: "(slack_id IS NOT NULL)"
    t.index ["username"], name: "index_users_on_username", unique: true
    t.index ["username"], name: "index_users_on_username_trgm", opclass: :gin_trgm_ops, using: :gin
  end

  create_table "visit_days", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.date "on", null: false
    t.integer "user_id", null: false
    t.index ["on"], name: "index_visit_days_on_on"
    t.index ["user_id", "on"], name: "index_visit_days_on_user_id_and_on", unique: true
  end

  create_table "weekly_quest_completions", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "quest_key", null: false
    t.bigint "user_id", null: false
    t.date "week_of", null: false
    t.index ["user_id", "quest_key", "week_of"], name: "index_weekly_quest_completions_on_user_key_and_week", unique: true
  end

  create_table "win_back_marks", force: :cascade do |t|
    t.string "key", null: false
    t.datetime "marked_at", null: false
    t.bigint "user_id", null: false
    t.index ["user_id", "key"], name: "index_win_back_marks_on_user_id_and_key", unique: true
  end

  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "activity_days", "users"
  add_foreign_key "admin_actions", "users", column: "actor_id"
  add_foreign_key "announcements", "users", column: "created_by_id", on_delete: :nullify
  add_foreign_key "arcade_plays", "users"
  add_foreign_key "arcade_runs", "users"
  add_foreign_key "badges", "users"
  add_foreign_key "campaign_enrollments", "campaign_paths"
  add_foreign_key "campaign_enrollments", "campaigns"
  add_foreign_key "campaign_enrollments", "shop_orders", column: "reward_order_id"
  add_foreign_key "campaign_enrollments", "users"
  add_foreign_key "campaign_paths", "campaigns"
  add_foreign_key "campaign_pauses", "campaign_enrollments"
  add_foreign_key "campaign_step_actions", "campaign_enrollments"
  add_foreign_key "campaign_step_actions", "campaign_steps"
  add_foreign_key "campaign_step_completions", "campaign_enrollments"
  add_foreign_key "campaign_step_completions", "campaign_steps"
  add_foreign_key "campaign_step_completions", "shop_orders", column: "reward_order_id"
  add_foreign_key "campaign_steps", "campaign_paths"
  add_foreign_key "campaign_steps", "campaigns"
  add_foreign_key "campaign_steps", "shop_items", column: "prize_item_id"
  add_foreign_key "campaigns", "shop_items", column: "reward_item_id"
  add_foreign_key "card_grant_payouts", "card_grants"
  add_foreign_key "card_grant_payouts", "shop_orders"
  add_foreign_key "card_grants", "shop_items"
  add_foreign_key "card_grants", "users"
  add_foreign_key "circuit_invitations", "circuits"
  add_foreign_key "circuit_invitations", "users", column: "invitee_id"
  add_foreign_key "circuit_invitations", "users", column: "inviter_id"
  add_foreign_key "circuit_memberships", "circuits"
  add_foreign_key "circuit_memberships", "users"
  add_foreign_key "circuit_nudges", "circuits"
  add_foreign_key "circuit_nudges", "users", column: "recipient_id"
  add_foreign_key "circuit_nudges", "users", column: "sender_id"
  add_foreign_key "circuit_week_members", "circuit_weeks"
  add_foreign_key "circuit_week_members", "users"
  add_foreign_key "circuit_weeks", "circuits"
  add_foreign_key "coding_days", "users"
  add_foreign_key "devlog_comments", "devlogs"
  add_foreign_key "devlog_comments", "users", column: "author_id"
  add_foreign_key "devlog_drafts", "projects"
  add_foreign_key "devlog_timelapses", "devlogs"
  add_foreign_key "devlogs", "projects"
  add_foreign_key "devlogs", "users"
  add_foreign_key "devlogs", "users", column: "reviewer_id"
  add_foreign_key "docs", "users", column: "updated_by_id"
  add_foreign_key "fish_catches", "users"
  add_foreign_key "former_usernames", "users"
  add_foreign_key "funnel_events", "users", on_delete: :cascade
  add_foreign_key "guestbook_stickers", "users"
  add_foreign_key "guestbook_stickers", "users", column: "placer_id"
  add_foreign_key "hackatime_links", "projects"
  add_foreign_key "hcb_connections", "users", column: "connected_by_id"
  add_foreign_key "hour_reviews", "projects"
  add_foreign_key "hour_reviews", "users", column: "reviewer_id"
  add_foreign_key "lapse_classifications", "projects"
  add_foreign_key "lapse_classifications", "users", column: "classified_by_id"
  add_foreign_key "ledger_entries", "users"
  add_foreign_key "ledger_entries", "users", column: "actor_id"
  add_foreign_key "loops_events", "users"
  add_foreign_key "map_chat_messages", "users"
  add_foreign_key "message_boat_likes", "message_boats"
  add_foreign_key "message_boat_likes", "users"
  add_foreign_key "message_boat_reports", "message_boats"
  add_foreign_key "message_boat_reports", "users"
  add_foreign_key "message_boats", "users"
  add_foreign_key "message_boats", "users", column: "removed_by_id"
  add_foreign_key "notifications", "users"
  add_foreign_key "page_activities", "users", on_delete: :cascade
  add_foreign_key "profile_comments", "users"
  add_foreign_key "profile_comments", "users", column: "author_id"
  add_foreign_key "project_assignments", "projects"
  add_foreign_key "project_assignments", "users", column: "reviewer_id", on_delete: :cascade
  add_foreign_key "project_check_runs", "projects"
  add_foreign_key "project_check_runs", "ship_snapshots"
  add_foreign_key "project_check_runs", "users", column: "overridden_by_id", on_delete: :nullify
  add_foreign_key "project_events", "projects"
  add_foreign_key "project_events", "users", column: "actor_id", on_delete: :nullify
  add_foreign_key "projects", "users"
  add_foreign_key "projects", "users", column: "claimed_by_id", on_delete: :nullify
  add_foreign_key "quest_completions", "users"
  add_foreign_key "review_comments", "project_events", on_delete: :cascade
  add_foreign_key "review_comments", "users", column: "author_id"
  add_foreign_key "review_payouts", "hour_reviews", on_delete: :nullify
  add_foreign_key "review_payouts", "project_events", on_delete: :cascade
  add_foreign_key "review_payouts", "projects", on_delete: :cascade
  add_foreign_key "review_payouts", "ship_snapshots", on_delete: :nullify
  add_foreign_key "review_payouts", "users", column: "paid_by_id", on_delete: :nullify
  add_foreign_key "review_payouts", "users", column: "reviewer_id", on_delete: :cascade
  add_foreign_key "review_payouts", "users", column: "spot_checked_by_id", on_delete: :nullify
  add_foreign_key "review_returns", "hour_reviews"
  add_foreign_key "review_returns", "users", column: "requested_by_id"
  add_foreign_key "review_skips", "projects", on_delete: :cascade
  add_foreign_key "review_skips", "users", on_delete: :cascade
  add_foreign_key "saved_shop_items", "shop_items"
  add_foreign_key "saved_shop_items", "users"
  add_foreign_key "shell_entries", "users"
  add_foreign_key "ship_note_revisions", "project_events", on_delete: :cascade
  add_foreign_key "ship_snapshots", "campaign_enrollments", on_delete: :nullify
  add_foreign_key "shop_item_options", "shop_items"
  add_foreign_key "shop_item_regions", "shop_items"
  add_foreign_key "shop_item_sources", "shop_items"
  add_foreign_key "shop_item_versions", "shop_items"
  add_foreign_key "shop_item_versions", "users", column: "actor_id"
  add_foreign_key "shop_option_values", "shop_item_options"
  add_foreign_key "shop_orders", "shop_items"
  add_foreign_key "shop_orders", "users"
  add_foreign_key "shop_orders", "users", column: "approved_by_id"
  add_foreign_key "shop_orders", "users", column: "fulfilled_by_id"
  add_foreign_key "shop_orders", "users", column: "held_by_id"
  add_foreign_key "shop_orders", "users", column: "refunded_by_id"
  add_foreign_key "shop_orders", "users", column: "rejected_by_id"
  add_foreign_key "shop_sales", "shop_items"
  add_foreign_key "slack_drops", "slack_huddles"
  add_foreign_key "slack_drops", "users", column: "claimed_by_id"
  add_foreign_key "solid_queue_batch_executions", "solid_queue_batches", column: "batch_id", on_delete: :cascade
  add_foreign_key "solid_queue_batch_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_blocked_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_claimed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_failed_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_ready_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_recurring_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "solid_queue_scheduled_executions", "solid_queue_jobs", column: "job_id", on_delete: :cascade
  add_foreign_key "staff_messages", "users"
  add_foreign_key "staff_messages", "users", column: "author_id", on_delete: :nullify
  add_foreign_key "sticker_grants", "users"
  add_foreign_key "sticker_grants", "users", column: "actor_id"
  add_foreign_key "tbh_games", "users"
  add_foreign_key "unlocks", "users"
  add_foreign_key "users", "users", column: "referrer_id"
  add_foreign_key "visit_days", "users"
  add_foreign_key "weekly_quest_completions", "users"
  add_foreign_key "win_back_marks", "users"
end
