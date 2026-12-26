# frozen_string_literal: true

class Devlog < ApplicationRecord
  include Hours
  include AttachedMedia
  include Mentioning

  acts_as_likeable

  belongs_to :project
  belongs_to :user
  belongs_to :reviewer, class_name: "User", optional: true
  has_many :devlog_comments, dependent: :destroy
  has_many :likes, as: :likeable, dependent: :destroy
  has_many :timelapses, -> { in_order }, class_name: "DevlogTimelapse", dependent: :destroy,
           autosave: true, inverse_of: :devlog

  BODY_MAX = 3_000
  BODY_MIN = 40
  NOTE_MAX = 500

  MEDIA_TYPES = %w[
    image/png image/jpeg image/gif image/webp image/avif
    video/mp4 video/webm video/quicktime
  ].freeze
  MEDIA_MAX_BYTES = 50.megabytes
  MEDIA_MAX_COUNT = 5

  enum :status, { pending: 0, approved: 1, rejected: 2 }, validate: true, default: :pending

  # DevlogDraft declares the same variant, so a draft's resized images are reused once it is posted.
  DISPLAY_VARIANT = { resize_to_limit: [ 1200, 1200 ], format: :webp }.freeze

  has_many_attached :media do |attachable|
    attachable.variant :display, **DISPLAY_VARIANT, preprocessed: :media_resizable?
  end

  normalizes :body, with: ->(body) { StyledText.plain(body) }
  validates :body, presence: { message: "is empty. Try writing a bit about what you completed!" },
            length: { minimum: BODY_MIN, maximum: BODY_MAX, allow_blank: true,
                      too_short: "needs at least %{count} characters" }
  validates :link, allow_blank: true, length: { maximum: 2_000 },
            format: { with: HttpUrl::FORMAT, message: HttpUrl::MESSAGE }
  validates :review_note, allow_blank: true, length: { maximum: NOTE_MAX }
  validates_attached_media :media, types: MEDIA_TYPES, max_bytes: MEDIA_MAX_BYTES,
                           type_message: "must be an image (PNG, JPEG, GIF, WebP, AVIF) " \
                                         "or a video (MP4, WebM, MOV)",
                           size_message: "must each be smaller than %{mb}MB",
                           max_count: MEDIA_MAX_COUNT, count_message: "can have at most %{count} files"
  validate :must_be_the_project_owner
  validate :the_slot_must_be_open, on: :create

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :oldest_first, -> { order(:created_at, :id) }
  scope :awaiting_review, -> { pending.order(:created_at) }
  scope :publicly_listed, -> {
    joins(project: :user).where(projects: { deleted_at: nil }).merge(User.publicly_visible)
                         .where.not(status: :rejected)
  }

  before_validation :inherit_user, on: :create
  before_validation :stamp_seconds, on: :create
  after_create :record_event
  after_create_commit -> { Quests::Weekly.settle!(user) }
  after_update_commit :settle_devlog_quest, if: :saved_change_to_status?
  after_destroy_commit -> { Quests::Weekly.unsettle!(user, at: created_at) }
  # One callback: Rails keeps only the last of two after_commit callbacks naming the same method.
  after_commit :uncount_from_unfinished_campaign_steps, on: %i[update destroy],
               if: -> { destroyed? || (saved_change_to_status? && rejected?) }
  after_commit :count_toward_campaign, on: %i[create update], if: -> { media.attached? }

  def event
    @event ||= project.events.shared.where(kind: :devlogged)
                      .find { |entry| entry.details&.dig("devlog_id") == id }
  end

  def covered_hours = hours(covered_seconds)

  # The stamp is the last edit, not the last save, so a no-op save leaves it alone.
  def edit!(attrs)
    assign_attributes(attrs)
    self.edited_at = Time.current if changes.except("body").any? || body_edited? ||
                                     attachment_changes.key?("media") || timelapses_changed?
    save
  end

  # Takes Lapse::Client::Timelapse values the caller has already checked are attachable.
  def choose_timelapses(chosen)
    keep = chosen.map(&:id)
    timelapses.each { |item| item.mark_for_destruction unless keep.include?(item.lapse_id) }
    present = timelapses.map(&:lapse_id)
    chosen.reject { |timelapse| present.include?(timelapse.id) }
          .each { |timelapse| timelapses.build(DevlogTimelapse.attributes_from(timelapse)) }
  end

  def timelapses_changed? = timelapses.any? { |item| item.new_record? || item.marked_for_destruction? }

  def viewable_timelapses = timelapses.reject { |item| item.new_record? || item.marked_for_destruction? }

  def edited? = edited_at.present?

  def mention_author = user

  def publicly_viewable? = project&.publicly_viewable? || false

  def mention_path
    Notification.routes.project_path(project, anchor: "devlog_#{id}")
  end

  # Per project, so time tracked on one project can't open paid devlogs on another.
  def self.seconds_since_last(project)
    project.counted_seconds - project.devlogs.maximum(:project_seconds_at).to_i
  end

  SECONDS_PER_COIN = 4.hours.to_i
  MAX_COINS = 2
  # ShopItem hour estimates assume this rate; it matches the old 2 coins per 8 hours.
  COINS_PER_HOUR = 3600.0 / SECONDS_PER_COIN

  Payout = Data.define(:covered_seconds, :coins, :carried_seconds) do
    def max? = coins == MAX_COINS
    def seconds_to_next_coin = SECONDS_PER_COIN - carried_seconds
  end

  # Time under 4 hours carries to the next devlog; time past the 8 hours that pay the maximum does not.
  def self.payout(project)
    last = project.devlogs.reorder(:project_seconds_at, :id).last
    covered = [ project.counted_seconds - last&.project_seconds_at.to_i, 0 ].max
    pool = [ last&.carried_seconds.to_i + covered, SECONDS_PER_COIN * MAX_COINS ].min
    coins = pool / SECONDS_PER_COIN
    Payout.new(covered_seconds: covered, coins: coins, carried_seconds: pool - (coins * SECONDS_PER_COIN))
  end

  def self.gate(project)
    "You can't devlog to this project right now." unless project.devloggable?
  end

  def self.open_for?(project) = gate(project).nil?

  # Paid with the whole submission at its release; a devlog can only be answered while that is still ahead.
  def approve!(reviewer:, note: nil)
    return false unless answerable?

    update!(status: :approved, reviewer: reviewer, reviewed_at: Time.current, review_note: note.presence)
    true
  end

  def reject!(reviewer:, note:)
    return false unless answerable?

    update!(status: :rejected, reviewer: reviewer, reviewed_at: Time.current,
            review_note: note.presence)
    Notices.devlog(self, approved: false, note: note)
    true
  end

  # Devlogs are reviewed as part of a submission, so they stay pending until the project is shipped or reshipped.
  def answerable? = pending? && project.decidable?

  # Only undoes the most recently answered devlog, and never one already paid — see #undoable?.
  def unreview!
    return false unless undoable?

    update!(status: :pending, reviewer: nil, reviewed_at: nil, review_note: nil)
  end

  def undoable? = !pending? && !paid? && latest_answer? && project.decidable?

  def latest_answer?
    project.devlogs.where.not(status: :pending)
           .reorder(reviewed_at: :desc, id: :desc).first&.id == id
  end

  # Called from here or Project#grant_release!, whichever finishes last; idempotent on `source` so it pays once.
  def pay!(actor: nil)
    return nil unless approved?

    LedgerEntry.grant!(user: user, kind: :devlogged, source: self, actor: actor || reviewer, coins: coins)
  end

  # Net of reversals: a payout clawed back by an approval revert leaves the devlog unpaid, so a later re-release can pay it again.
  def paid? = LedgerEntry.paid?(user: user, kind: :devlogged, source: self)

  def self.paid_ids(devlog_ids)
    return {}.to_set if devlog_ids.blank?

    paid = LedgerEntry.where(kind: :devlogged, source_type: name, source_id: devlog_ids)
                      .group(:source_id).count
    reversed = LedgerEntry.where(kind: :devlog_reversed, source_type: name, source_id: devlog_ids)
                          .group(:source_id).count
    paid.filter_map { |id, count| id if count > reversed.fetch(id, 0) }.to_set
  end

  def self.latest_answered_id_for(project)
    project.devlogs.where.not(status: :pending)
           .reorder(reviewed_at: :desc, id: :desc).pick(:id)
  end

  def viewable_media = media.attachments.select(&:persisted?)

  def self.video?(attachment) = attachment.blob.content_type.start_with?("video/")

  # Preprocessing is decided per devlog, not per file, so any resizable image turns it on.
  def media_resizable? = media.attachments.any? { |item| item.blob&.content_type.in?(RESIZABLE_TYPES) }

  def media_for_display(attachment) = display_url(attachment, :display)

  private

  # Bodies saved before CRLF was normalized differ from the submitted copy only in their line endings.
  def body_edited? = will_save_change_to_body? && body_in_database.to_s.gsub("\r\n", "\n") != body

  # Review can finish weeks later, so the quest is taken back or paid again in the week the devlog was posted.
  def settle_devlog_quest
    if rejected?
      Quests::Weekly.unsettle!(user, at: created_at)
    elsif status_before_last_save == "rejected"
      Quests::Weekly.settle!(user, on: created_at.in_time_zone(user.time_zone_or_default).to_date)
    end
  end

  # The uniqueness index would refuse a repeat, but that error aborts record!'s locking transaction.
  def count_toward_campaign
    return if rejected?
    return if CampaignStepAction.exists?(subject: self, kind: CampaignStep.kinds[:write_devlogs],
                                         campaign_enrollment: user.campaign_enrollments.active)

    enrollment = user.campaign_enrollments.active.first
    step = enrollment&.current_step
    # Reviewing or editing a devlog from before the step opened, or from during a pause, must not count it.
    return if step.nil? || created_at < enrollment.step_opened_at(step) || enrollment.paused_at?(created_at)

    Campaigns::Progress.record!(user: user, kind: :write_devlogs, subject: self)
  end

  # Otherwise posting, deleting and reposting the same devlog fills a devlog step. Finished steps keep their credit.
  def uncount_from_unfinished_campaign_steps
    finished = CampaignStepCompletion.where(campaign_enrollment_id: CampaignStepAction.where(subject: self)
                                                                                       .select(:campaign_enrollment_id))
                                     .select(:campaign_step_id)
    CampaignStepAction.where(subject: self).where.not(campaign_step_id: finished).delete_all
  end

  def inherit_user
    self.user ||= project&.user
  end

  # Stamped at write time so later hours can't retroactively change what an earlier devlog covered.
  def stamp_seconds
    self.seconds_at = user&.counted_seconds.to_i
    return if project.nil?

    # Save's transaction is already open here, so two posts at once can't both spend the same carried time.
    project.lock! if project.persisted?
    payout = self.class.payout(project)
    self.project_seconds_at = project.counted_seconds
    self.covered_seconds = payout.covered_seconds
    self.coins = payout.coins
    self.carried_seconds = payout.carried_seconds
  end

  # `body` is kept on the event as a fallback for history if the devlog is later deleted.
  def record_event
    project.events.create!(actor: user, kind: :devlogged, visibility: :shared,
                           body: body.truncate(160), details: { "devlog_id" => id })
  end

  def must_be_the_project_owner
    return if project.blank? || user.blank?

    errors.add(:base, "You can only devlog on your own project.") if project.user_id != user_id
  end

  def the_slot_must_be_open
    return if project.blank? || user.blank?
    return if project.user_id != user_id

    reason = self.class.gate(project)
    errors.add(:base, reason) if reason
  end
end
