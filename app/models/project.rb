# frozen_string_literal: true

class Project < ApplicationRecord
  include Hours
  include AttachedMedia
  include StoredShareCard

  SCREENSHOT_TYPES = %w[image/png image/jpeg image/webp image/avif].freeze
  SCREENSHOT_MAX_BYTES = 10.megabytes

  CLAIM_LENGTH = 30.minutes
  # A reship after a rejection waits this long for the reviewer who rejected it before anyone else can claim it.
  RESHIP_HOLD = 24.hours
  MIN_SHIP_HOURS = 3

  belongs_to :user
  belongs_to :claimed_by, class_name: "User", optional: true
  has_many :review_skips, dependent: :delete_all
  has_many :assignments, class_name: "ProjectAssignment", dependent: :destroy
  has_many :assigned_reviewers, through: :assignments, source: :reviewer
  has_many :hackatime_links, dependent: :destroy
  has_many :hour_reviews, dependent: :destroy
  has_many :ship_snapshots, dependent: :destroy
  has_many :check_runs, class_name: "ProjectCheckRun", dependent: :destroy
  has_many :events, -> { oldest_first }, class_name: "ProjectEvent", dependent: :destroy,
           inverse_of: :project
  has_many :devlogs, -> { oldest_first }, dependent: :destroy, inverse_of: :project
  has_one :devlog_draft, dependent: :delete
  acts_as_followable
  has_many :follower_follows, class_name: "Follow", as: :followable, dependent: :destroy
  has_one_attached :screenshot do |attachable|
    attachable.variant :card, resize_to_limit: [ 960, 600 ], format: :webp, preprocessed: :screenshot_resizable?
  end

  accepts_nested_attributes_for :hackatime_links, allow_destroy: true

  attribute :high_quality, :boolean, default: false

  enum :status, { draft: 0, submitted: 1, rejected: 2, approved: 3 }, validate: true

  enum :project_type, { software: 0, hardware: 1 }, validate: { allow_nil: true }

  PLATFORMS = {
    "web" => "Web (playable in a browser)",
    "android" => "Android",
    "ios" => "iOS",
    "linux" => "Linux",
    "windows" => "Windows",
    "macos" => "macOS",
    "other" => "Other"
  }.freeze

  # deduction_pending: Telescreen passed it with hours to deflate, and an admin has to approve the cut before release.
  # could_not_review: an organizer rejected it on Telescreen without a fraud finding, so staff decide what happens to it.
  enum :integrity_status, { unchecked: 0, pending: 1, passed: 2, failed: 3, deduction_pending: 4, could_not_review: 5 },
       prefix: :integrity, validate: true

  scope :kept, -> { where(deleted_at: nil) }
  default_scope { kept }

  scope :including_deleted, -> { unscope(where: :deleted_at) }
  scope :deleted, -> { including_deleted.where.not(deleted_at: nil) }

  # Ships wait out an open fraud case, or the owner's suspension or Hackatime ban, rather than take a reviewer's time.
  scope :awaiting_review, lambda {
    submitted.unflagged.where(fraud_case_open: false).joins(:user).merge(User.in_good_standing).order(:shipped_at)
  }
  scope :flagged, -> { where.not(flagged_at: nil).order(:flagged_at) }
  scope :unflagged, -> { where(flagged_at: nil) }
  scope :tagged_since_flag, lambda { |user|
    where.not(flagged_at: nil).where(
      ProjectAssignment.where(reviewer_id: user.id).where("project_assignments.project_id = projects.id")
                       .where("project_assignments.created_at >= projects.flagged_at").arel.exists
    )
  }
  scope :assigned_to, ->(user) { where(id: ProjectAssignment.where(reviewer_id: user.id).select(:project_id)) }
  scope :not_assigned_to, ->(user) { where.not(id: ProjectAssignment.where(reviewer_id: user.id).select(:project_id)) }
  scope :reviewed, -> { where(status: [ :approved, :rejected ]) }
  scope :awaiting_release, -> { approved.where(released_at: nil) }
  scope :integrity_unsent, lambda {
    integrity_unchecked.where(ProjectEvent.unsent_integrity_checks.where("project_events.project_id = projects.id")
                                          .where("project_events.created_at >= projects.shipped_at").arel.exists)
  }
  # Approved by a reviewer, and the fraud check has either finished or couldn't be sent.
  scope :awaiting_admin_release, lambda {
    awaiting_release.where.not(integrity_status: %i[unchecked pending]).or(awaiting_release.integrity_unsent)
  }
  scope :could_not_review_undecided, -> { integrity_could_not_review.submitted.or(integrity_could_not_review.awaiting_release) }
  scope :claimable_by, lambda { |user|
    where("projects.claimed_by_id IS NULL OR projects.claimed_by_id = ? OR projects.claimed_until < ?",
          user.id, Time.current)
  }

  scope :not_draft, -> { where.not(status: :draft) }

  def self.reship_sql
    "EXISTS (SELECT 1 FROM project_events WHERE project_events.project_id = projects.id " \
      "AND project_events.kind = #{ProjectEvent.kinds.fetch('reshipped')})"
  end

  COUNTED_SECONDS_SQL = "(SELECT COALESCE(SUM(hackatime_links.counted_seconds), 0) FROM hackatime_links " \
                        "WHERE hackatime_links.project_id = projects.id)"

  scope :reshipped, -> { where(reship_sql) }
  scope :first_shipped, -> { where.not(reship_sql) }
  scope :matching, ->(term) {
    where("projects.title ILIKE :t OR projects.user_id IN " \
          "(SELECT id FROM users WHERE users.name ILIKE :t OR users.username ILIKE :t)", t: term)
  }

  TRAILED_FIELDS = %w[title description repo_url demo_url project_type min_hours_waived].freeze

  normalizes :title, :description, with: ->(text) { StyledText.plain(text) }
  validates :title, presence: true, length: { maximum: 120 }
  validates :description, presence: true, length: { maximum: 5_000 }
  validates :repo_url, :demo_url, allow_blank: true,
            format: { with: HttpUrl::FORMAT, message: HttpUrl::MESSAGE }
  validate :tutorial_links_must_be_urls
  validates :tutorial_links, length: { maximum: 10, too_long: "can have at most %{count} links" }
  validates :elsewhere_programs, length: { maximum: 500 }
  validates :screenshot, :repo_url, :demo_url, presence: { message: "is needed to ship" }, on: :ship
  validates :project_type, presence: { message: "is needed to ship: software or hardware" }, on: :ship
  validate :hackatime_project_must_be_linked, on: :ship
  validate :platforms_must_be_known
  validate :software_must_name_a_platform, on: :ship
  validates :elsewhere_programs, presence: { message: "is needed: list which other programs this project was submitted to" },
            on: :ship, if: :submitted_elsewhere
  before_validation { self.platforms = [] if hardware? }

  validates_attached_media :screenshot, types: SCREENSHOT_TYPES,
                           max_bytes: SCREENSHOT_MAX_BYTES,
                           type_message: "must be an image (PNG, JPEG, WebP or AVIF)",
                           size_message: "must be smaller than %{mb}MB"
  validate :submissions_must_be_unlocked
  validate :owner_must_not_have_aged_out, on: :create
  validate :reviewed_links_must_stay
  validate :hackatime_names_must_be_known

  # Names posted that the owner's Hackatime account doesn't list; set by the controller, never stored.
  attribute :unknown_hackatime_project_names, default: -> { [] }

  scope :newest_first, -> { order(created_at: :desc) }
  scope :real, -> { where(tutorial: false) }

  # The feed puts work with something to read first: the newest devlog wins, then a filled-out
  # project (demo, screenshot, a real description) beats a bare one, then newest.
  FEED_DESCRIPTION_MIN = 80

  scope :publicly_listed, -> {
    real.joins(:user).merge(User.publicly_visible)
  }

  # `as_of` holds the order still while someone pages through it.
  scope :for_feed, ->(as_of = Time.current) {
    publicly_listed
      .where(created_at: ..as_of)
      .joins(Project.sanitize_sql_array([ "LEFT JOIN (SELECT project_id, MAX(created_at) AS at FROM devlogs " \
                                  "WHERE created_at <= ? GROUP BY project_id) " \
                                  "latest_devlogs ON latest_devlogs.project_id = projects.id", as_of ]))
      .joins("LEFT JOIN active_storage_attachments screenshots ON screenshots.record_type = 'Project' " \
             "AND screenshots.record_id = projects.id AND screenshots.name = 'screenshot'")
      .select("projects.*, latest_devlogs.at AS latest_devlog_at, " \
              "(CASE WHEN COALESCE(projects.demo_url, '') <> '' THEN 1 ELSE 0 END " \
              " + CASE WHEN screenshots.id IS NULL THEN 0 ELSE 1 END " \
              " + CASE WHEN LENGTH(projects.description) >= #{FEED_DESCRIPTION_MIN} THEN 1 ELSE 0 END) " \
              "AS completeness")
      .order(Arel.sql("latest_devlogs.at DESC NULLS LAST, completeness DESC, projects.created_at DESC, projects.id DESC"))
  }

  before_save { @screenshot_replaced = persisted? && attachment_changes.key?("screenshot") }
  before_update :capture_link_names

  after_update :record_edit
  after_create :grant_first_draft

  def shippable? = !submitted? && !deleted? && !awaiting_release? && !permanently_rejected?

  def permanently_rejected? = permanently_rejected_at.present?

  # Approved by a reviewer but the integrity check hasn't released the reward yet; a reship now would drop that round.
  def awaiting_release? = approved? && !reward_released?

  def awaiting_fraud_check?
    awaiting_release? && (integrity_pending? || (integrity_unchecked? && !integrity_unsent?))
  end

  def integrity_unsent?
    integrity_unchecked? && events.unsent_integrity_checks.exists?(created_at: shipped_at..)
  end

  def coins_awaiting_check
    return 0 unless awaiting_release?

    round_coins + devlogs.approved.reject(&:paid?).sum(&:coins)
  end

  # Deletion and flags are separate from this.
  def reward_state
    return status.to_sym unless approved?

    reward_released? ? :released : :awaiting_release
  end

  # Any kept project of a visible owner is public, whatever its review status; the review
  # verdict itself is never shown outside the owner's and reviewers' pages.
  def publicly_viewable? = !deleted? && user.profile_visible?

  def share_card_renderer = ProjectShareCard

  def share_card_filename = "#{title.parameterize.presence || 'project'}-#{id}"

  def missing_to_ship
    [ ("a project type" if project_type.blank?), ("a screenshot" unless screenshot.attached?),
      ("a repository URL" if repo_url.blank?), ("a demo URL" if demo_url.blank?),
      ("a Hackatime project" unless hackatime_linked?),
      ("#{MIN_SHIP_HOURS} tracked hours" if hackatime_linked? && under_min_ship_hours?) ].compact
  end

  def under_min_ship_hours? = !min_hours_waived? && tracked_seconds < MIN_SHIP_HOURS * 3600

  def ready_to_ship? = shippable? && missing_to_ship.empty?

  def shipped_before? = events.where(kind: [ :shipped, :reshipped ]).exists?

  # `coins` is nil (not 0) when nothing has been paid yet.
  Ship = Data.define(:number, :shipped_at, :verdict, :decided_at, :reviewer, :message, :review,
                     :window_start, :window_end, :coins) do
    def decided? = verdict.present?
    def approved? = verdict.to_s == "approved"
  end

  def ship_history = @ship_history ||= build_ship_history

  # The current ship is left out until it has been decided.
  def past_ships = ship_history.last&.decided? ? ship_history : ship_history[0...-1]

  private def build_ship_history
    reviews = hour_reviews.index_by(&:id)
    ships = []

    events.includes(:actor).reorder(:created_at, :id).each do |event|
      case event.kind.to_sym
      when :shipped, :reshipped
        opened = ships.last&.dig(:decided_at) || ships.last&.dig(:shipped_at) ||
                 user&.counting_start_on || created_at
        ships << { number: ships.size + 1, shipped_at: event.created_at, verdict: nil,
                   decided_at: nil, reviewer: nil, message: nil, review: nil,
                   window_start: opened, window_end: event.created_at }
      when :approved, :rejected
        current = ships.last
        next if current.nil? || current[:verdict].present?

        current.merge!(verdict: event.kind, decided_at: event.created_at, reviewer: event.actor,
                       message: event.body, review: reviews[event.details&.dig("hour_review_id")])
      when :reverted
        struck = ships.reverse_each.find { |attrs| attrs[:verdict].to_s == "approved" }
        struck&.merge!(verdict: :reverted)
      end
    end

    paid = ledger_by_ship(ships)
    ships.map.with_index do |attrs, i|
      Ship.new(**attrs, coins: paid[i]&.sum(&:coins))
    end
  end

  # A grant belongs to the ship it was paid during; a reversal belongs to the ship of the grant it undoes,
  # which can be an earlier one when an approval is reverted after a reship.
  def ledger_by_ship(ships)
    return {} if ships.empty?

    index_at = ->(time) { ships.rindex { |attrs| attrs[:shipped_at] <= time } || 0 }
    key = ->(kind, entry) { [ kind, entry.source_type, entry.source_id, entry.generation ] }
    grants, reversals = ledger_entries.to_a.partition { |entry| !entry.reversal? }

    owners = {}
    by_ship = Hash.new { |hash, i| hash[i] = [] }
    grants.each do |entry|
      i = index_at.(entry.created_at)
      by_ship[i] << entry
      owners[key.(LedgerEntry::REVERSALS[entry.kind], entry)] = i
    end
    reversals.each do |entry|
      by_ship[owners.fetch(key.(entry.kind, entry)) { index_at.(entry.created_at) }] << entry
    end
    by_ship
  end

  def platforms=(value)
    super(Array(value).map(&:to_s).reject(&:blank?).uniq)
  end

  def platform_labels = platforms.map { |key| PLATFORMS.fetch(key, key) }

  # Blank rows are dropped so an empty extra link box posts nothing.
  def tutorial_links=(value)
    super(Array(value).map(&:to_s).map(&:strip).reject(&:blank?).uniq)
  end

  def used_tutorial? = tutorial_links.any?

  def latest_ship_event = events.where(kind: %i[shipped reshipped]).reorder(:created_at, :id).last

  def ship_note = latest_ship_event&.body

  def ship_note_editable?
    return false unless submitted?

    ship = latest_ship_event
    ship.present? && events.where(kind: %i[approved rejected]).where("project_events.id > ?", ship.id).none?
  end

  # Returns the problem to show the owner, or nil once the note is saved.
  def edit_ship_note(text)
    text = text.to_s.strip
    # Verdicts take the same lock, so a note can't change under a decision.
    with_lock do
      ship = latest_ship_event
      if !ship_note_editable?
        "You can't edit this note because a reviewer has already made a decision."
      elsif ship.reshipped? && text.blank?
        "Write what's new since your last ship."
      elsif text.length > ProjectEvent::MAX_BODY_LENGTH
        "Your note can't be longer than 5,000 characters."
      elsif text != ship.body.to_s
        ship.replace_ship_note!(text)
        nil
      end
    end
  end

  TUTORIAL_FIELDS = { title: "Practice project",
                      description: "A practice project for the tutorial. Nobody reviews it." }.freeze

  # Practice projects keep the description they were created with; it was reworded on 2026-12-02.
  DEFAULT_TUTORIAL_DESCRIPTIONS = [ TUTORIAL_FIELDS[:description],
                                    "A practice project for the tutorial. It's never reviewed." ].freeze

  scope :without_default_tutorials, lambda {
    defaults = Project.unscoped.where(tutorial: true, title: TUTORIAL_FIELDS[:title], description: DEFAULT_TUTORIAL_DESCRIPTIONS)
    where.not(id: defaults.select(:id))
  }

  TUTORIAL_SCREENSHOT = Rails.root.join("public/tutorial-screenshot.png")

  def attach_tutorial_screenshot
    screenshot.attach(io: File.open(TUTORIAL_SCREENSHOT), filename: "tutorial-screenshot.png",
                      content_type: "image/png")
  end

  # Approved on the spot with no snapshot, check run or hours: nothing here is reviewed or paid per hour.
  def finish_tutorial!(actor:)
    return false unless tutorial? && draft?

    transaction do
      self.bypass_submission_lock = true
      update!(status: :approved, shipped_at: Time.current)
      events.create!(actor: actor, kind: :shipped, visibility: :shared)
      events.create!(actor: nil, kind: :approved, visibility: :shared,
                     body: "Approved automatically because it's the practice project for the tutorial.")
      LedgerEntry.grant!(user: user, kind: :onboarding_completed)
    end
    true
  end

  # Why the owner can't ship right now, or nil when they can.
  def ship_problem(summary:, check_run:, acknowledged_checks:)
    if user.last_name_incomplete?
      "Your Hack Club account needs your full last name before you can ship. See the banner at the top of the page."
    elsif !user.can_ship?
      "Your identity needs to be verified before you can ship. See the banner at the top of the page."
    elsif !user.address_on_file?
      "You can't ship yet because Voyage doesn't have your shipping address."
    elsif under_min_ship_hours?
      "A project needs at least #{MIN_SHIP_HOURS} tracked hours before you can ship it. It has #{(tracked_seconds / 360) / 10.0} so far."
    elsif shipped_before? && summary.blank?
      "Write what's new since your last ship before reshipping."
    elsif check_run.nil? || !check_run.usable_for?(self)
      "The automated checks haven't finished for your current links. Wait for them, then press Ship again."
    elsif check_run.blocking_failures.any?
      "Fix these before shipping: #{check_run.blocking_failures.map(&:label).to_sentence}."
    elsif check_run.unacknowledged(acknowledged_checks).any?
      "Tick the warnings you're shipping past: #{check_run.unacknowledged(acknowledged_checks).map(&:label).to_sentence}."
    end
  end

  def ship!(actor:, tags: nil, summary: nil, check_run: nil, acknowledged_checks: [])
    return finish_tutorial!(actor: actor) if tutorial?
    return false unless shippable?
    # Gated and paid on the owner, not `actor` — an admin shipping on someone's behalf still hands in and pays that person's work.
    return false unless user.can_ship?

    snapshot = nil
    replaced_check = nil
    rejected_by = events.rejected.order(:id).last&.actor if rejected?
    Notices.standing_change(user, alone: true) do
      transaction do
        # A second request that loaded the project before the first ship landed must see it as shipped.
        lock!
        next unless shippable?

        replaced_check = open_integrity_check if rejected?
        kind = shipped_before? ? :reshipped : :shipped
        assign_attributes(tags.to_h.with_indifferent_access
                              .slice(:platforms, :submitted_elsewhere, :elsewhere_programs,
                                     :tutorial_links))
        assign_attributes(status: :submitted, shipped_at: Time.current, released_at: nil)
        # Every ship gets its own integrity check; clearing the Telescreen id drops late outcomes for the last one.
        assign_attributes(integrity_status: :unchecked, integrity_checked_at: nil,
                          integrity_reason: nil, integrity_deflate_seconds: nil, fraud_project_id: nil,
                          fraud_case_open: false)
        self.flagged_at = nil if integrity_flagged? || flagged_with?(APPROVED_ELSEWHERE_FLAG) ||
                                 flagged_with?(SUBMITTED_ELSEWHERE_FLAG)
        save!(context: :ship)
        details = check_run ? { "check_run_id" => check_run.id, "acknowledged_checks" => acknowledged_checks } : nil
        events.create!(actor: actor, kind: kind, visibility: :shared, details: details,
                       body: summary.to_s.strip.presence)
        snapshot = ShipSnapshot.open!(self, at: shipped_at)
        check_run&.update!(ship_snapshot: snapshot)
        LedgerEntry.grant!(user: user, kind: kind, source: self)
      end
    end
    forget_ship_state
    return false unless snapshot

    ShipSnapshotFetchJob.perform_later(snapshot.id)
    HackatimeRefreshJob.perform_later(id)
    withdraw_integrity_check!(replaced_check, signed_off_by: rejected_by)
    FraudSubmissionJob.perform_later(id)
    flag_approved_elsewhere!(check_run) if check_run
    if rejected_by&.can_review? && decidable_by?(rejected_by) && rejected_by.id != user_id
      hand_back_to!(rejected_by)
      Notification.record!(user: rejected_by, actor: actor, kind: :review, subject: self,
                           title: "#{title} was shipped again after you rejected it",
                           body: "It's yours for #{RESHIP_HOLD.inspect}. After that, any reviewer can take it.",
                           path: Rails.application.routes.url_helpers.review_project_path(self))
    end

    true
  end

  def decidable? = submitted? && !deleted?

  def approve!(reviewer:, message:, justification:, hours: nil, high_quality: false, details: {})
    decide!(:approved, reviewer: reviewer, body: message, justification: justification,
            hours: hours, high_quality: high_quality, details: details)
  end

  def reject!(reviewer:, reason:)
    decide!(:rejected, reviewer: reviewer, body: reason)
  end

  def tracked_seconds = hackatime_links.sum(&:counted_seconds)

  def tracked_hours = hours(tracked_seconds)

  def approved_seconds = hour_reviews.live.sum(:approved_seconds)
  def approved_hours = hours(approved_seconds)

  def reviewed_seconds = hour_reviews.live.sum(:tracked_seconds)
  def reviewed_hours = hours(reviewed_seconds)

  def unreviewed_seconds = [ tracked_seconds - reviewed_seconds, 0 ].max

  def last_hour_review = hour_reviews.newest_first.first

  def current_ship_snapshot
    return @current_ship_snapshot if defined?(@current_ship_snapshot)

    @current_ship_snapshot = if ship_snapshots.loaded?
      ship_snapshots.max_by { |snapshot| [ snapshot.created_at, snapshot.id ] }
    else
      ship_snapshots.newest_first.first
    end
  end

  # Review pages read ship history, the current snapshot and shared events several times each; the
  # copies live until reload or the next ship.
  def forget_ship_state
    @ship_history = @shared_events = nil
    remove_instance_variable(:@current_ship_snapshot) if defined?(@current_ship_snapshot)
  end

  def reload(...)
    forget_ship_state
    super
  end

  # A round starts where the last approved one ended, so a reverted round's hours come back up for
  # review. Rounds approved before snapshots existed counted up to the approval itself.
  def next_window_start_at
    last = hour_reviews.live.newest_first.first
    return last.ship_snapshot.window_end_at if last&.ship_snapshot
    return last.created_at if last

    start_on = user.counting_start_on
    start_on ? start_on.in_time_zone.beginning_of_day : created_at
  end

  def next_hour_review(reviewer: nil, ai_reduced: true)
    snapshot = current_ship_snapshot
    review = HourReview.new(
      project: self, reviewer: reviewer, ship_snapshot: snapshot,
      tracked_seconds: snapshot&.tracked_seconds.to_i,
      ai_seconds: snapshot&.window_ai_seconds.to_i,
      art_seconds: snapshot&.window_art_seconds.to_i,
      ai_reduced: ai_reduced
    )
    review.recompute
    review.approved_seconds = review.computed_seconds
    review
  end

  def integrity_check_sent!(fraud_id)
    attrs = { fraud_project_id: fraud_id.presence }.compact
    attrs[:integrity_status] = :pending if integrity_unchecked?
    return if attrs.empty?

    update_columns(**attrs, updated_at: Time.current)
  end

  # Sent and still without an outcome, so Telescreen may still accept a withdrawal.
  def open_integrity_check = (fraud_project_id if fraud_project_id.present? && integrity_pending?)

  def withdraw_integrity_check!(fraud_id, signed_off_by:)
    return if fraud_id.blank? || !Fraud::Client.configured?

    FraudWithdrawalJob.perform_later(id, fraud_id, signed_off_by&.display_name || "Voyage")
  end

  # A reship has already moved on to its own check, so only the check still on the project is cleared.
  # A rejection reopened before the withdrawal ran needs a check of its own again.
  def integrity_check_withdrawn!(fraud_id)
    events.create!(kind: :commented, visibility: :internal, body: "Withdrawn from Telescreen before a fraud review.",
                   details: { WITHDRAWN_DETAIL => fraud_id })
    return unless fraud_project_id == fraud_id

    update_columns(fraud_project_id: nil, integrity_status: :unchecked, updated_at: Time.current)
    FraudSubmissionJob.perform_later(id) if submitted?
  end

  WITHDRAWN_DETAIL = "withdrawn_fraud_project_id"

  def withdrawals_since(time)
    events.where("details->>? IS NOT NULL", WITHDRAWN_DETAIL).where(created_at: time..).count
  end

  # Unchecked blocks too once Telescreen is configured: a ship that never reached it is flagged for an admin to release by hand.
  def integrity_blocking?
    return false if integrity_passed?

    integrity_pending? || integrity_rejected? || integrity_deduction_pending? || Fraud::Client.configured?
  end

  def integrity_rejected? = integrity_failed? || integrity_could_not_review?

  def reward_released? = released_at.present?

  # 1 is next up; nil once reviewed, or while a flag, a fraud case or a restriction on the owner keeps it out of the queue.
  def review_queue_position
    return unless submitted? && flagged_at.nil? && !fraud_case_open? && shipped_at
    return if user.hidden_from_public?

    Project.awaiting_review.where(shipped_at: ..shipped_at).count
  end

  def claimed_by_other?(user) = claimed_by_id.present? && claimed_by_id != user.id && claimed_until&.future?

  # Relative, since claimed_until is stored in UTC and reviewers are in every time zone.
  def claim_time_left
    minutes = [ ((claimed_until - Time.current) / 60).ceil, 1 ].max
    return "#{minutes} more #{'minute'.pluralize(minutes)}" if minutes < 90

    hours = (minutes / 60.0).round
    "#{hours} more #{'hour'.pluralize(hours)}"
  end

  # Conditional update so two reviewers opening the page at once can't both take it.
  def claim!(user)
    # Opening a reship held for this reviewer keeps the longer hold rather than cutting it to CLAIM_LENGTH.
    return true if claimed_by_id == user.id && claimed_until && claimed_until > CLAIM_LENGTH.from_now

    taken = self.class.where(id: id).claimable_by(user)
                .update_all(claimed_by_id: user.id, claimed_until: CLAIM_LENGTH.from_now) == 1
    reload if taken
    taken
  end

  # Tagged as well as claimed, so the reship tops their own list and stays tagged once the hold lapses.
  def hand_back_to!(reviewer)
    retag!(actor: nil, reviewers: (assigned_reviewers.to_a + [ reviewer ]).uniq)
    # Conditional, so a reviewer who claimed it in the moment since the ship keeps it.
    self.class.where(id: id).claimable_by(reviewer)
        .update_all(claimed_by_id: reviewer.id, claimed_until: RESHIP_HOLD.from_now, updated_at: Time.current)
    reload
  end

  # Matches on the holder the reviewer saw, so a claim that changed hands since is left alone.
  def take_over_claim!(user, from:)
    return false if from.blank? || !can_claim?(user)

    taken = self.class.where(id: id, claimed_by_id: from).where.not(claimed_by_id: user.id)
                .update_all(claimed_by_id: user.id, claimed_until: CLAIM_LENGTH.from_now) == 1
    reload if taken
    taken
  end

  def can_claim?(user)
    decidable_by?(user) && (user_id != user.id || user.can_review_own_work?)
  end

  def release_claim!(user = nil)
    scope = self.class.where(id: id)
    scope = scope.where(claimed_by_id: user.id) if user
    scope.update_all(claimed_by_id: nil, claimed_until: nil)
    reload
  end

  def unpaid_devlog_coins
    counted = devlogs.approved.pluck(:id, :coins).to_h
    paid = Devlog.paid_ids(counted.keys)
    counted.sum { |id, coins| paid.include?(id) ? 0 : coins }
  end

  def ledger_entries
    LedgerEntry.where(source: self)
               .or(LedgerEntry.where(kind: [ :devlogged, :devlog_reversed ], source: devlogs))
               .order(:created_at)
  end

  def paid_coins
    paid = ledger_entries.pluck(:coins)
    paid.sum if paid.any?
  end

  def record_integrity!(passed:, reason: nil, at: nil, deflate_seconds: nil)
    store_integrity!(passed: passed, reason: reason, at: at, deflate_seconds: deflate_seconds)
    apply_integrity!(passed: passed)
  end

  # The columns only, so a caller can write them under a row lock and run the side effects after it.
  # deflate_seconds is nil without a deduction, and 0 for one whose hours Telescreen didn't give.
  def store_integrity!(passed:, reason: nil, at: nil, deflate_seconds: nil, could_not_review: false)
    status = if could_not_review then :could_not_review
    elsif !passed then :failed
    elsif deflate_seconds then :deduction_pending
    else :passed
    end
    self.bypass_submission_lock = true
    update!(integrity_status: status,
            fraud_case_open: false,
            integrity_deflate_seconds: (deflate_seconds if passed),
            integrity_reason: reason.presence,
            integrity_checked_at: at || Time.current)
  end

  # integrity_checked_at keeps the time of the revert, so an older outcome delivered late still loses to it.
  def clear_integrity!(at: nil)
    self.bypass_submission_lock = true
    own_flag = integrity_flagged?
    transaction do
      update!(integrity_status: :pending, integrity_reason: nil, integrity_deflate_seconds: nil,
              integrity_checked_at: at || Time.current,
              **(own_flag ? { flagged_at: nil } : {}))
      events.create!(kind: own_flag ? :unflagged : :commented, visibility: :internal,
                     body: "The fraud decision was reverted on Telescreen. The integrity check is pending again.")
    end
    undo_failed_integrity_rejection!
  end

  def apply_integrity!(passed:)
    undo_failed_integrity_rejection! unless integrity_failed?
    lower_outdated_integrity_flag!

    if integrity_deduction_pending?
      withhold_reward!(reason: deduction_hours_missing? ? "Telescreen proposed a deduction without giving the hours." :
                                 "Telescreen proposed removing #{hours(integrity_deflate_seconds)}h.")
      flag_for_deduction! if submitted? || approved?
    elsif integrity_could_not_review?
      withhold_reward!(reason: "An organizer rejected this project on Telescreen after fraud reviewers couldn't review it.")
      if submitted? || approved?
        user.hold_open_orders!(ShopOrder::UNREVIEWED_INTEGRITY)
        flag_for_could_not_review!
      end
    elsif passed
      release_reward! || ((submitted? || approved?) && Notices.integrity_passed(self))
    else
      ReviewPayout.void_for!(self, reason: "The fraud check failed.")
      # The rejection message covers the held orders too.
      orders_held = user.hold_open_orders!(ShopOrder::FAILED_INTEGRITY, announce: !permanently_rejectable?)
      orders_held += user.shop_orders.on_hold.where(hold_reason: ShopOrder::UNREVIEWED_INTEGRITY)
                         .update_all(hold_reason: ShopOrder::FAILED_INTEGRITY, updated_at: Time.current)
      reason = [ FAILED_INTEGRITY_REASON, (ORDERS_HELD_NOTE if orders_held.positive?) ].compact.join(" ")
      return if reject_permanently!(actor: nil, reason: reason)

      # A deleted project can't be rejected, but its paid reward is still removed.
      withhold_reward!(reason: "The integrity check did not pass after the reward was paid.")
      flag_for_failed_integrity!
    end
    user.release_unreviewed_integrity_holds! if passed
  end

  # Members read this, so it never includes Telescreen's reason.
  FAILED_INTEGRITY_REASON = "The project didn't pass its fraud check."
  ORDERS_HELD_NOTE = "Your open shop orders are on hold."

  # The block runs inside the payout's transaction, so a record it fails to write rolls the payout back.
  def release_reward!(override_by: nil, &on_release)
    return false unless awaiting_release?
    return false if integrity_blocking? && override_by.nil?

    released = nil
    extra = Notices.standing_change(user) { released = grant_release!(override_by: override_by, &on_release) }
    return false if released.nil?

    Notices.released(self, coins: released.sum(&:coins), gems: released.sum(&:gems), extra: extra)
    Notification.reward_released!(self)
    Circuits::Settle.for_project(self)
    true
  end

  # An admin's release past a held integrity check; recorded so the override is visible later.
  def release_by!(actor:, reason:)
    raise ArgumentError, "a manual release needs a reason" if reason.blank?
    # Approving the deduction at the full hours releases it instead, so the status and the flag are settled too.
    return false unless awaiting_release? && !integrity_deduction_pending?

    released = release_reward!(override_by: actor) do
      events.create!(actor: actor, kind: :commented, visibility: :internal,
                     body: "Reward released by hand: #{reason}")
      unflag!(actor: actor, body: "The payout was released by hand.") if flagged_with?(COULD_NOT_REVIEW_FLAG)
      AdminAction.record(actor: actor, target: self, action: "project.release",
                         changes: { "reason" => reason, "integrity_status" => integrity_status })
    end
    user.release_unreviewed_integrity_holds!(actor: actor) if released
    released
  end

  # Airtable::YswsRow matches stored corrections on this text, so changing it stops earlier deductions being recognized.
  DEDUCTION_REASON = "Fraud review deduction approved."
  DEDUCTION_FLAG = "deduction"
  COULD_NOT_REVIEW_FLAG = "could_not_review"
  APPROVED_ELSEWHERE_FLAG = "approved_elsewhere"
  SUBMITTED_ELSEWHERE_FLAG = "submitted_to_other_programs"

  def deduction_hours_missing? = integrity_deduction_pending? && integrity_deflate_seconds.to_i.zero?

  def deduction_approvable? = integrity_deduction_pending? && awaiting_release? && !deleted?

  # An admin, or a reviewer an admin tagged after the flag; never the owner.
  def deduction_approvable_by?(user)
    deduction_approvable? && user.present? && user.id != user_id && (user.admin? || tagged_since_flag?(user))
  end

  # The Telescreen project covers this ship only, so the cut applies to its round, not to earlier ones.
  def deduction_round = hour_reviews.live.newest_first.first

  def proposed_deduction_seconds
    round = deduction_round
    [ deduction_base_seconds(round) - integrity_deflate_seconds.to_i, 0 ].max if round
  end

  # A deduction already approved on this round lowered its hours, so a re-decided outcome starts from the hours before it.
  def deduction_base_seconds(round)
    first = AdminAction.where(target: self, action: "project.approve_deduction", created_at: round.created_at..)
                       .order(:id).first
    first&.details&.dig("approved_seconds", "from") || round.approved_seconds
  end

  def deduction_member_reason(round, seconds)
    cut = hours(round.tracked_seconds - seconds)
    less = " (#{cut} less than submitted)" if cut.positive?
    "After the fraud review, your project was approved for #{hours(seconds)} hours#{less}."
  end

  # Corrects the round to `seconds` (never above what the reviewer approved before any deduction), passes the check and pays out.
  # The correction and the status change commit together, so a failure can't leave the hours cut with the deduction still open.
  # Returns nil when done, otherwise the reason it wasn't.
  def approve_deduction!(actor:, seconds:)
    unchanged_round = nil
    error = with_lock do
      next "There's no deduction waiting for approval." unless deduction_approvable?
      next "Only an admin, or a reviewer an admin tagged, can approve this deduction." unless deduction_approvable_by?(actor)

      round = deduction_round
      next "There's no approved round to correct." unless round

      was = round.approved_seconds
      base = deduction_base_seconds(round)
      seconds = seconds.to_i.clamp(0, base)
      if seconds != was && !round.correct_hours!(seconds: seconds, by: actor, reason: DEDUCTION_REASON,
                                                 member_reason: deduction_member_reason(round, seconds))
        next "The hours couldn't be corrected."
      end

      own_flag = flagged_with?(DEDUCTION_FLAG)
      self.bypass_submission_lock = true
      update!(integrity_status: :passed, **(own_flag ? { flagged_at: nil } : {}))
      events.create!(actor: actor, kind: own_flag ? :unflagged : :commented, visibility: :internal,
                     body: "Approved hours changed from #{hours(was)} to #{hours(seconds)} after fraud review.")
      AdminAction.record(actor: actor, target: self, action: "project.approve_deduction",
                         changes: { "deflate_seconds" => integrity_deflate_seconds,
                                    "approved_seconds" => { "from" => was, "to" => seconds } })
      ReviewPayout.deduct_for!(self, hour_review: round, cut_seconds: base - seconds)
      unchanged_round = round if seconds == was
      nil
    end
    return error if error

    release_reward!
    patch_deflation_cell(unchanged_round) if unchanged_round&.exported?
    nil
  end

  # No correction ran, so nothing else rewrites the row. The payout is already out, so a failed patch is reported, not raised.
  private def patch_deflation_cell(round)
    Airtable::YswsRecord.patch_deflation!(round)
  rescue Airtable::Client::Error => e
    Sentry.capture_exception(e, extra: { project_id: id, hour_review_id: round.id })
  end

  # A revert also leaves the project rejected, but its ship reads `reverted`; reopening that would pay the round again.
  def reopenable? = rejected? && !deleted? && !permanently_rejected? && !!current_ship_snapshot&.rejected?

  def reopen_rejection!(actor:, reason:)
    raise ArgumentError, "a reopen needs a reason" if reason.blank?

    transaction do
      lock!
      return false unless reopenable?

      self.bypass_submission_lock = true
      update!(status: :submitted)
      current_ship_snapshot.update!(verdict: :pending, decided_at: nil)
      widen_pending_window!
      events.create!(actor: actor, kind: :commented, visibility: :internal, body: "Rejection reopened: #{reason}")
      AdminAction.record(actor: actor, target: self, action: "project.reopened", changes: { "reason" => reason })
    end
    snapshot = current_ship_snapshot
    ShipSnapshotFetchJob.perform_later(snapshot.id) unless snapshot.fetched?
    FraudSubmissionJob.perform_later(id) if fraud_project_id.blank? && Fraud::Client.configured?
    true
  end

  PERMANENT_REJECTION_NOTE = "This project can't be shipped again."

  # Still true when an earlier attempt set the time but failed before the approval was reverted.
  def permanently_rejectable?
    !draft? && !tutorial? && !deleted? && !(rejected? && permanently_rejected?)
  end

  # Reverts only the current ship's approval; rounds approved before it keep their hours and coins.
  def reject_permanently!(actor:, reason:)
    raise ArgumentError, "a permanent rejection needs a reason" if reason.blank?

    was = with_lock do
      next unless permanently_rejectable?

      # Set before the status changes, so the owner can't reship in between.
      update_columns(permanently_rejected_at: Time.current, flagged_at: nil, updated_at: Time.current)
      AdminAction.record(actor: actor, target: self, action: "project.permanently_rejected",
                         changes: { "reason" => reason })
      status
    end
    return false unless was

    body = "#{reason} #{PERMANENT_REJECTION_NOTE}"
    case was
    when "approved" then revert!(actor: actor, reason: body)
    when "submitted" then reject!(reviewer: actor, reason: body)
    else
      entry = events.create!(actor: actor, kind: :rejected, visibility: :shared, body: body)
      Notices.verdict(self, verdict: :rejected, reason: body, anchor: entry.anchor)
      Notification.review!(self, reason: body, gem: false)
    end
    reload.rejected?
  end

  # The project stays rejected; the owner can ship it again.
  def allow_reships!(actor:, reason:)
    raise ArgumentError, "allowing reships needs a reason" if reason.blank?

    allowed = with_lock do
      next false unless permanently_rejected?

      update_columns(permanently_rejected_at: nil, updated_at: Time.current)
      events.create!(actor: actor, kind: :commented, visibility: :internal, body: "Reships allowed again: #{reason}")
      AdminAction.record(actor: actor, target: self, action: "project.reships_allowed", changes: { "reason" => reason })
      true
    end
    Notices.reships_allowed(self) if allowed
    allowed
  end

  # An admin's own permanent rejection stays until an admin undoes it.
  def undo_failed_integrity_rejection!
    return unless permanently_rejected?
    return if AdminAction.exists?(target: self, action: "project.permanently_rejected",
                                  created_at: permanently_rejected_at..)

    allow_reships!(actor: nil, reason: "Telescreen reversed the failed fraud check.")
  end

  # Members read ledger reasons on the coins page, so this one leaves out why the reward was withheld.
  WITHHELD_LEDGER_REASON = "Removed for now while a staff member takes a second look at the review."

  # Takes back a released round's grants but leaves the approval standing, so a later pass or a manual release pays it again.
  # Returns the amounts removed, zero when nothing had been paid.
  def withhold_reward!(reason:)
    reversals = []
    extra = Notices.standing_change(user) do
      transaction do
        lock!
        next unless reward_state == :released

        self.bypass_submission_lock = true
        update!(released_at: nil)
        since = revertible_review&.created_at || events.where(kind: :approved).maximum(:created_at)
        reversals = reverse_round_grants!(since: since, actor: nil, reason: WITHHELD_LEDGER_REASON)
        events.create!(kind: :commented, visibility: :internal,
                       body: "Reward withheld: #{reason} #{-reversals.sum(&:coins)} coins removed.")
      end
    end
    if reversals.any?
      Circuits::Settle.for_project(self)
      Campaigns::Progress.hold_rewards_for!(self, round: revertible_review)
    end
    { coins: -reversals.sum(&:coins), gems: -reversals.sum(&:gems), extra: extra }
  end

  # The latest approved round still standing; after a reship it is the previous approval.
  def revertible_review = hour_reviews.live.newest_first.first

  def revertible? = approved? || revertible_review.present?

  # Reverts the latest standing approval, whether or not a later ship is waiting or was rejected.
  # `remove_airtable` deletes the round's row from the YSWS table first; if that fails nothing changes.
  # `round_id` makes the revert fail when another revert already took that round, instead of reverting the one before it.
  def revert!(actor:, reason:, remove_airtable: false, round_id: nil)
    raise ArgumentError, "a revert needs a reason" if reason.blank?

    target = revertible_review
    return false if round_id && target&.id != round_id
    removed_record = nil
    if remove_airtable && target&.exported?
      Airtable::YswsRecord.delete!(target)
      removed_record = target.airtable_record_id
      # Cleared before the lock: a concurrent revert can make the transaction below bail or revert a different round.
      target.update_columns(airtable_record_id: nil, exported_at: nil)
    end

    review = nil
    reversals = []
    done = false
    extra = Notices.standing_change(user) do
      transaction do
        lock!
        review = hour_reviews.live.newest_first.first
        next if round_id && review&.id != round_id
        next unless approved? || review

        self.bypass_submission_lock = true
        ship = review&.ship_snapshot || (ship_snapshots.approved.newest_first.first if approved?)
        ship&.update!(verdict: :reverted)

        review&.update!(reverted_at: Time.current, reverted_by_id: actor&.id)
        ReviewPayout.void_for!(self, reason: "The approval was reverted.", hour_review: review, ship_snapshot: ship)
        removed_record = nil unless review&.id == target&.id

        since = review&.created_at || events.where(kind: :approved).maximum(:created_at)
        reopen_approved_devlogs!
        reversals = reverse_round_grants!(since: since, actor: actor, reason: reason)

        if approved?
          update!(status: :rejected, high_quality: false, released_at: nil)
        elsif submitted?
          widen_pending_window!
        end

        events.create!(actor: actor, kind: :reverted, visibility: :shared, body: reason,
                       details: { "reviewer_id" => review&.reviewer_id,
                                  "hour_review_id" => review&.id,
                                  "airtable_record_removed" => removed_record,
                                  "clawed_coins" => -reversals.sum(&:coins),
                                  "clawed_gems" => -reversals.sum(&:gems) }.compact)
        AdminAction.record(actor: actor, target: self, action: "project.revert",
                           changes: { "reason" => reason, "hour_review_id" => review&.id,
                                      "airtable_record_removed" => removed_record }.compact)
        done = true
      end
    end
    return false unless done

    Notices.reverted(self, reason: reason, coins: -reversals.sum(&:coins),
                     gems: -reversals.sum(&:gems), extra: extra)
    Circuits::Settle.for_project(self)
    Campaigns::Progress.hold_rewards_for!(self, round: review)
    snapshot = current_ship_snapshot
    ShipSnapshotFetchJob.perform_later(snapshot.id) if submitted? && snapshot && !snapshot.fetched?
    if review&.exported?
      Sentry.capture_message("Reverted round was already exported to Airtable as " \
                             "#{review.airtable_record_id}; the external row needs manual cleanup.",
                             extra: { project_id: id })
    elsif removed_record && review&.unified_submitted?
      Sentry.capture_message("Reverted round's YSWS row was removed, but it had already been submitted " \
                             "to the Unified DB; that record needs manual cleanup.",
                             extra: { project_id: id, airtable_record_id: removed_record })
    end
    true
  end

  def flagged? = flagged_at.present?

  # A flagged project is the admins' until an admin tags a reviewer on it; tags from before the flag don't count.
  def decidable_by?(user) = decidable? && (!flagged? || !!user&.admin? || tagged_since_flag?(user))

  def tagged_since_flag?(user)
    user.present? && flagged? && assignments.where(reviewer_id: user.id, created_at: flagged_at..).exists?
  end

  def retaggable_by?(user) = !flagged? || !!user&.admin?

  # The events that explain each project's flag, by project id, loaded together for a list.
  def self.flag_reasons(projects)
    flagged = projects.select(&:flagged?)
    notes = ProjectEvent.internal.where(project_id: flagged.map(&:id))
    notes = notes.flagged.or(notes.commented.where(actor_id: nil)).includes(:actor).order(:id).group_by(&:project_id)
    flagged.to_h { |project| [ project.id, project.flag_reasons_in(notes.fetch(project.id, [])) ] }
  end

  def flag_reasons = self.class.flag_reasons([ self ]).fetch(id, [])

  # The newest note of each kind, so a corrected fraud result replaces the one before it.
  def flag_reasons_in(notes)
    flag = notes.reverse.find(&:flagged?)
    notes.select { |note| note == flag || explains_flag?(note, flag) }
         .reverse.uniq { |note| flag_kind(note) || note.id }.reverse
  end

  def flag_reason_outdated?(note)
    note.created_at < shipped_at || (note.unsent_integrity_check? && !integrity_unchecked?)
  end

  # A project that was already flagged gets a comment instead of a second flag.
  private def explains_flag?(note, flag)
    kind = flag_kind(note)
    return false if kind.nil? || flag_reason_outdated?(note)
    return true if kind == :unsent
    return false unless flag && note.commented? && note.id > flag.id

    case kind
    when DEDUCTION_FLAG then integrity_deduction_pending?
    when COULD_NOT_REVIEW_FLAG then integrity_could_not_review?
    else true
    end
  end

  private def flag_kind(note)
    return :unsent if note.unsent_integrity_check?

    [ DEDUCTION_FLAG, COULD_NOT_REVIEW_FLAG, APPROVED_ELSEWHERE_FLAG, SUBMITTED_ELSEWHERE_FLAG ]
      .find { |detail| note.details&.dig(detail) }
  end

  def flag!(actor:, body:, details: nil)
    event = ProjectEvent.new(project: self, actor: actor, kind: :flagged,
                             visibility: :internal, body: body, details: details)
    return false unless event.valid?

    transaction do
      self.bypass_submission_lock = true # flagging/unflagging works after a round closes too
      # Only an admin can decide a flagged project, so the flagger's claim would only lock the admin out.
      update!(flagged_at: Time.current, claimed_by_id: nil, claimed_until: nil)
      event.save!
    end

    true
  end

  # Runs on shipping and when the reviewer-only checks finish, since either can come last. Once per ship, so a
  # flag an admin cleared stays cleared.
  def flag_approved_elsewhere!(check_run)
    result = check_run.reload.result_list.find { |row| row.key == "approved_elsewhere_since_start" && row.failed? }
    return false if result.nil?

    with_lock do
      next false unless decidable? && check_run.matches?(self)
      next false if events.where(created_at: shipped_at..).exists?([ "details->>? = 'true'", APPROVED_ELSEWHERE_FLAG ])

      flag_or_comment!(result.message.truncate(ProjectEvent::MAX_BODY_LENGTH), APPROVED_ELSEWHERE_FLAG)
      true
    end
  end

  # Once per program and ship, so a flag an admin cleared only comes back for another program. The body lists every
  # program because flag_reasons shows only the newest note.
  def flag_submitted_elsewhere!(fraud_id, submissions)
    start = user.counting_start_on
    submissions = submissions.select { |submission| submission.submitted_on >= start } if start
    return false if submissions.empty?

    with_lock do
      next false unless decidable? && fraud_project_id == fraud_id

      programs = submissions.map(&:program)
      next false if (programs - programs_noted_this_ship).empty?

      list = submissions.map { |submission| "#{submission.program} on #{submission.submitted_on}" }.to_sentence
      body = "Telescreen shows that this repository was also submitted to #{list}."
      flag_or_comment!(body.truncate(ProjectEvent::MAX_BODY_LENGTH), SUBMITTED_ELSEWHERE_FLAG, "programs" => programs)
      true
    end
  end

  # A comment beside a fraud flag stops counting once that flag is lowered automatically, since no admin acted on it.
  private def programs_noted_this_ship
    this_ship = events.where(created_at: shipped_at..)
    lowered_id = this_ship.where(kind: :unflagged, actor_id: nil).maximum(:id).to_i
    this_ship.where("details->>? = 'true'", SUBMITTED_ELSEWHERE_FLAG)
             .reject { |note| note.commented? && note.id < lowered_id }
             .flat_map { |note| note.details["programs"] }
  end

  def unflag!(actor:, body:)
    event = ProjectEvent.new(project: self, actor: actor, kind: :unflagged,
                             visibility: :internal, body: body)
    return false unless event.valid?

    transaction do
      self.bypass_submission_lock = true
      update!(flagged_at: nil)
      event.save!
    end

    true
  end

  # --- Tagging a reviewer ------------------------------------------------

  # Replaces the tagged set with `reviewers`, one event per person added or
  # removed. Not a claim: any reviewer can still decide it. Only the queue
  # changes — a tagged reviewer sees it in their own list first.
  def retag!(actor:, reviewers:)
    return false unless retaggable_by?(actor)

    wanted = reviewers.select(&:can_review?).index_by(&:id)
    current = assignments.includes(:reviewer).index_by(&:reviewer_id)

    transaction do
      current.each_value do |assignment|
        next if wanted.key?(assignment.reviewer_id)

        assignment.destroy!
        tag_event!(actor, :unassigned, assignment.reviewer)
      end

      wanted.each_value do |reviewer|
        next if current.key?(reviewer.id)

        assignments.create!(reviewer: reviewer)
        tag_event!(actor, :assigned, reviewer)
      end
    end

    assignments.reset
    assigned_reviewers.reset
    true
  end

  def comment!(actor:, body:, internal:)
    event = events.create!(actor: actor, kind: :commented, body: body,
                           visibility: internal ? :internal : :shared)

    event
  end

  def shared_events = @shared_events ||= events.shared.includes(:actor).to_a

  def devloggable? = !deleted? && !tutorial? && !permanently_rejected?

  # Every pending devlog, not just this round's: a revert puts a reverted round's devlogs back here.
  def devlogs_awaiting_review = devlogs.pending

  def last_decided_at = events.where(kind: [ :approved, :rejected ]).maximum(:created_at)

  def owner_editable? = !submitted? && !deleted?

  def deleted? = deleted_at.present?

  def deletable? = !approved? && !tutorial? && !ship_snapshots.approved.exists?

  def delete_by!(actor:, reason: nil)
    return false unless deletable?

    transaction do
      self.bypass_submission_lock = true
      update!(deleted_at: Time.current)
      events.create!(actor: actor, kind: :deleted, body: reason.presence,
                     visibility: :internal)
    end
    true
  end

  def restore_by!(actor:)
    return false unless deleted?

    transaction do
      self.bypass_submission_lock = true
      update!(deleted_at: nil)
      events.create!(actor: actor, kind: :restored, visibility: :internal)
    end
    true
  end

  def counted_seconds = hackatime_links.sum(&:counted_seconds)

  def counted_hours = hours(counted_seconds)

  def screenshot_viewable? = screenshot.attachment&.persisted? || false

  def screenshot_resizable? = resizable_attachment?(:screenshot)

  def screenshot_card = attachment_for_display(:screenshot, :card)

  def screenshot_box
    return nil unless screenshot_viewable?

    box = screenshot.blob.metadata.values_at("width", "height")
    box.all? { |side| side.to_i.positive? } ? box : nil
  end

  attr_accessor :bypass_submission_lock
  attr_reader :edit_trail

  after_save { self.bypass_submission_lock = false }

  # Only the current round is correctable (HourReview#correctable?), so the first standing `approved`
  # entry written after it is this round's grant; a round not yet released has none and will be paid
  # at the corrected figure by grant_release!.
  def repay_round!(review, actor:, reason:)
    grant = LedgerEntry.where(user: user, kind: :approved, source: self)
                       .where(created_at: review.created_at..).order(:created_at, :id)
                       .find { |entry| !LedgerEntry.reversed?(entry) }
    return nil if grant.nil?

    coins = ShopItem.coins_for_hours(review.approved_seconds / 3600.0)
    return nil if coins == grant.coins

    transaction do
      next unless LedgerEntry.reverse!(grant, actor: actor, reason: reason)

      LedgerEntry.grant!(user: user, kind: :approved, source: self, coins: coins, actor: actor, once: false)
      events.create!(actor: actor, kind: :commented, visibility: :internal,
                     body: "Reward adjusted from #{grant.coins} to #{coins} coins to match the corrected hours.")
      [ grant.coins, coins ]
    end
  end

  private

  def decide!(verdict, reviewer:, body:, justification: nil, hours: nil, high_quality: false,
              details: {})
    released = nil
    extra = Notices.standing_change(user) do
      released = record_decision(verdict, reviewer, body, justification, hours, high_quality, details)
    end
    withdraw_integrity_check!(open_integrity_check, signed_off_by: reviewer) if verdict.to_sym == :rejected
    entry = events.shared.where(kind: verdict).last
    review = hour_reviews.find_by(id: entry&.details&.dig("hour_review_id"))
    Notices.verdict(self, verdict: verdict, reason: body, extra: extra, anchor: entry&.anchor,
                    hours: review&.approved_hours, coins: released.to_a.sum(&:coins),
                    gems: released.to_a.sum(&:gems))
    Notification.review!(self, reason: body, gem: high_quality && verdict.to_sym == :approved)
  end

  def record_decision(verdict, reviewer, body, justification, hours = nil, high_quality = false,
                      details = {})
    transaction do
      # Locked here so two reviewers cannot both record a verdict for the same submission.
      lock!
      raise ActiveRecord::RecordInvalid, self unless decidable?

      self.bypass_submission_lock = true # verdicts skip the lock; ship! doesn't
      update!(status: verdict, high_quality: verdict == :approved && !!high_quality)
      current_ship_snapshot&.decide!(verdict)

      review = record_hours(hours, reviewer) if verdict == :approved && hours.present?

      details = details.to_h.stringify_keys
      details["hour_review_id"] = review.id if review
      decision = events.create!(actor: reviewer, kind: verdict, body: body, visibility: :shared,
                                details: details.presence)
      ReviewPayout.record!(decision)
      events.create!(actor: reviewer, kind: :justified, body: justification,
                     visibility: :internal) if justification.present?
    end

    return unless verdict == :approved

    # After the release, so a ship whose check already passed finishes a campaign with its reward paid.
    grant_release!.tap do
      record_campaign_ship!
      Circuits::Settle.for_project(self)
    end
  end

  # The name is copied in so a renamed or deleted account still reads as it
  # did at the time.
  def tag_event!(actor, kind, reviewer)
    events.create!(actor: actor, kind: kind, visibility: :internal,
                   details: { "reviewer_id" => reviewer.id, "reviewer_name" => reviewer.display_name })
  end


  def record_hours(review, reviewer)
    review.project = self
    review.reviewer ||= reviewer
    review.recompute if review.computed_seconds.zero?
    review.save!

    events.create!(actor: reviewer, kind: :hours, visibility: :internal,
                   body: hours_entry_body(review))
    review
  end

  def hours_entry_body(review)
    lines = [ "Approved for #{review.approved_hours}h of #{review.tracked_hours}h tracked this ship." ]

    if review.window_ai_seconds.positive?
      lines << if review.ai_reduced
        "#{review.ai_hours}h of that is AI coding, counted at a third. " \
        "#{review.ai_deduction_hours}h were removed."
      else
        "#{review.ai_hours}h of that is AI coding, counted in full: the " \
        "reduction was switched off."
      end
    end

    lines << "Adjusted from #{review.computed_hours}h: #{review.justification}" if review.adjusted?
    lines.join(" ")
  end

  # A round's grants are paid at its release, which is never before its approval, so `since` is the approval time.
  def reverse_round_grants!(since:, actor:, reason:)
    grants = LedgerEntry.where(user: user, kind: [ :approved, :high_quality ], source: self)
                        .or(LedgerEntry.where(user: user, kind: :devlogged, source: devlogs))
    grants = grants.where(created_at: since..) if since
    grants.reject { |entry| LedgerEntry.reversed?(entry) }
          .filter_map { |entry| LedgerEntry.reverse!(entry, actor: actor, reason: reason) }
  end

  # Every approved devlog goes back to pending so the next review reads them all again; paid ones were just reversed.
  def reopen_approved_devlogs!
    devlogs.approved.each do |devlog|
      devlog.update_columns(status: Devlog.statuses[:pending], reviewer_id: nil, reviewed_at: nil, review_note: nil,
                            updated_at: Time.current)
    end
  end

  # A waiting ship's window started where the reverted round ended; it now starts where the last standing round did.
  def widen_pending_window!
    snapshot = current_ship_snapshot
    return unless snapshot&.pending?

    start = next_window_start_at
    return if snapshot.window_start_at == start

    snapshot.update!(window_start_at: start, tracked_seconds: 0, ai_seconds: nil, art_seconds: nil,
                     lapse_seconds: nil, art_overlap_seconds: nil, fetched_at: nil, fetch_error: nil)
  end

  # The entries paid, possibly none for a reship; nil if a race with the verdict, webhook, or a revert released it first.
  def grant_release!(override_by: nil)
    entries = transaction do
      lock! # re-checked under lock — verdict, webhook, and a revert can race here
      next unless awaiting_release?
      next if integrity_blocking? && override_by.nil?

      self.bypass_submission_lock = true
      update!(released_at: Time.current)
      paid = devlogs.approved.filter_map(&:pay!)
      paid << LedgerEntry.grant!(user: user, kind: :approved, source: self, coins: round_coins, once: false)
      paid << LedgerEntry.grant!(user: user, kind: :high_quality, source: self) if high_quality?
      yield if block_given?
      paid.compact
    end

    unless entries.nil?
      ReviewPayout.release_for!(self)
      export_hours!
      # A round approved before ship steps counted at approval is counted here instead.
      record_campaign_ship!
      Campaigns::Progress.release_held_rewards!(user)
    end
    entries
  end

  # Pays this round's hours only; earlier rounds were paid at their own release.
  def round_coins = ShopItem.coins_for_hours(hour_reviews.live.newest_first.first&.approved_seconds.to_i / 3600.0)

  # The review round is the subject, so each approved reship of one project counts as its own ship.
  # Checked across enrollments, so a ship counted on one campaign isn't counted again after a switch.
  def record_campaign_ship!
    round = hour_reviews.live.newest_first.first
    subject = round || self
    return if CampaignStepAction.exists?(subject: subject, kind: CampaignStep.kinds[:ship_project])

    snapshot = round&.ship_snapshot || current_ship_snapshot
    enrollment = snapshot ? snapshot.campaign_enrollment : user.campaign_enrollments.active.first
    Campaigns::Progress.record!(user: user, kind: :ship_project, subject: subject, enrollment: enrollment,
                                approved_seconds: round&.approved_seconds, approved_at: round&.created_at)
  end

  def export_hours!
    review = last_hour_review
    return if review.nil? || review.exported?

    YswsExportJob.perform_later(review.id)
  end

  def flag_for_failed_integrity!
    return if flagged? || permanently_rejected?

    # The reason is left out: reviewers read flag events, and it can hold internal fraud notes.
    flag!(actor: nil, body: "The integrity check did not pass.")
  end

  def flag_for_deduction!
    body = if deduction_hours_missing?
      "Fraud review passed this project with a deduction but didn't give the hours to deduct. " \
        "An admin must enter the approved hours before the payout goes out."
    else
      "Fraud review proposed removing #{hours(integrity_deflate_seconds)} hours. " \
        "An admin must approve the deduction before the payout goes out."
    end
    flag_or_comment!(body, DEDUCTION_FLAG)
  end

  def flag_for_could_not_review!
    flag_or_comment!("Fraud reviewers couldn't review this project, which isn't a fraud finding. " \
                     "An organizer then rejected it on Telescreen. " \
                     "An admin must release the payout by hand or reject the project.", COULD_NOT_REVIEW_FLAG)
  end

  # A project already flagged for something else keeps that flag; the outcome is noted beside it.
  def flag_or_comment!(body, detail, extra = {})
    details = { detail => true, **extra }
    return events.create!(kind: :commented, visibility: :internal, body: body, details: details) if flagged?

    flag!(actor: nil, body: body, details: details)
  end

  def lower_outdated_integrity_flag!
    outdated = (flagged_with?(DEDUCTION_FLAG) && !integrity_deduction_pending?) ||
               (flagged_with?(COULD_NOT_REVIEW_FLAG) && !integrity_could_not_review?)
    unflag!(actor: nil, body: "The fraud result changed on Telescreen.") if outdated
  end

  def integrity_flagged? = flagged_with?(DEDUCTION_FLAG) || flagged_with?(COULD_NOT_REVIEW_FLAG)

  def flagged_with?(detail)
    flagged? && !!events.where(kind: :flagged).order(:id).last&.details&.dig(detail)
  end

  def capture_link_names
    @link_names_change = nil
    return unless association(:hackatime_links).loaded?

    before = hackatime_links.reject(&:new_record?).map(&:hackatime_project_name_in_database).sort
    after = hackatime_links.reject(&:marked_for_destruction?).map(&:hackatime_project_name).sort
    @link_names_change = [ before, after ] if before != after
  end

  def record_edit
    @edit_trail = nil
    return if Current.actor.blank?

    diff = saved_changes.slice(*TRAILED_FIELDS).transform_values do |(before, after)|
      { "from" => truncate_for_trail(before), "to" => truncate_for_trail(after) }
    end
    diff["screenshot"] = { "from" => nil, "to" => "replaced" } if @screenshot_replaced
    if @link_names_change
      before, after = @link_names_change.map { |names| truncate_for_trail(names.join(", ")) }
      diff["hackatime_projects"] = { "from" => before, "to" => after }
    end

    return if diff.empty?

    events.create!(actor: Current.actor, kind: :edited, visibility: :internal,
                   details: diff)
    @edit_trail = diff
  end

  def grant_first_draft
    LedgerEntry.grant!(user: user, kind: :first_project_created) unless tutorial?
  end

  def truncate_for_trail(value) = value.to_s.presence&.truncate(160)

  def platforms_must_be_known
    unknown = platforms - PLATFORMS.keys
    errors.add(:platforms, "has options that don't exist: #{unknown.join(', ')}") if unknown.any?
  end

  def tutorial_links_must_be_urls
    bad = tutorial_links.reject { |link| link.length <= 2_000 && link.match?(HttpUrl::FORMAT) }
    errors.add(:tutorial_links, "must be http:// or https:// URLs: #{bad.join(', ')}") if bad.any?
  end

  def hackatime_linked? = hackatime_links.reject(&:marked_for_destruction?).any?

  def hackatime_project_must_be_linked
    errors.add(:base, "Link a Hackatime project before you can ship.") unless hackatime_linked?
  end

  def software_must_name_a_platform
    return unless software? && platforms.empty?

    errors.add(:platforms, "is needed to ship: pick at least one")
  end

  def owner_must_not_have_aged_out
    return if user.nil? || user.can_start_projects?

    errors.add(:base, user.aged_out_message)
  end

  def submissions_must_be_unlocked
    return if bypass_submission_lock
    return unless Setting.submissions_locked?

    errors.add(:base, Setting.current.default_locked_message)
  end

  def reviewed_links_must_stay
    leaving = hackatime_links.select(&:marked_for_destruction?)
    return if leaving.empty? || !hour_reviews.live.exists?

    names = leaving.map(&:hackatime_project_name).to_sentence
    errors.add(:base, "#{names} can't be unlinked: this project has approved hours. " \
                      "A site admin can revert the review first if the link is wrong.")
  end

  def hackatime_names_must_be_known
    unknown = Array(unknown_hackatime_project_names)
    return if unknown.empty?

    errors.add(:base, "Your Hackatime account has no project named #{unknown.to_sentence}. " \
                      "Pick from the list, or refresh if it's new.")
  end
end
