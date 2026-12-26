# frozen_string_literal: true

class Notification < ApplicationRecord
  belongs_to :user
  belongs_to :subject, polymorphic: true, optional: true

  enum :kind, { review: 0, delivery: 1, streak: 2, comment: 3, mention: 4, circuit: 5, like: 6, follow: 7,
                welcome: 8, coins: 9, campaign: 10, message: 11, project: 12, identity: 13, hackatime: 14,
                nudge: 15 }

  # Shown first and counted in the bell until the member fixes what they ask for; reading them doesn't clear them.
  PINNED_KINDS = %w[identity hackatime].freeze

  # Reviews, deliveries, coins, welcome, campaign and staff messages report money or decisions, so they can't be muted.
  MUTABLE_KINDS = { "like" => "Likes and reactions", "follow" => "Follows", "comment" => "Comments", "mention" => "Mentions",
                    "circuit" => "Circuits", "nudge" => "Nudges", "streak" => "Streaks", "project" => "Projects" }.freeze

  validates :title, :path, presence: true

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :unread, -> { where(read_at: nil) }
  scope :pinned, -> { where(kind: PINNED_KINDS) }
  scope :unpinned, -> { where.not(kind: PINNED_KINDS) }

  def self.routes = Rails.application.routes.url_helpers

  # Never for the person who caused it: a comment on your own page is not news to you.
  def self.record!(user:, kind:, title:, path:, subject: nil, body: nil, payload: {}, actor: nil)
    return if user.nil? || (actor.present? && actor == user) || user.muted_notification_kind?(kind)

    create!(user: user, kind: kind, subject: subject, title: title, body: body, path: path,
            payload: payload)
  end

  # One row per subject per local day; later actors update it. The block gets how many others joined the first actor.
  def self.batch!(user:, kind:, subject:, actor:, path:, &title)
    return if user.nil? || actor.nil? || actor == user || user.muted_notification_kind?(kind)

    day = user.today.iso8601
    note = where(user: user, kind: kind, subject: subject).find_by("payload->>'on' = ?", day)
    actor_ids = note ? note.payload.fetch("actor_ids", []) : []
    return note if actor_ids.include?(actor.id)

    actor_ids += [ actor.id ]
    attrs = { title: title.call(actor_ids.size - 1), path: path, read_at: nil, created_at: Time.current,
              payload: { "on" => day, "actor_ids" => actor_ids } }
    note ? note.tap { it.update!(attrs) } : create!(user: user, kind: kind, subject: subject, **attrs)
  end

  # While the row is unread, later comments by the same actor on the same devlog or profile replace it.
  def self.comment!(user:, actor:, on:, subject:, title:, body:, path:)
    return if user.nil? || actor.nil? || actor == user || user.muted_notification_kind?(:comment)

    target = "#{on.class.name}:#{on.id}"
    note = unread.comment.where(user: user)
                 .find_by("payload->>'actor_id' = ? AND payload->>'target' = ?", actor.id.to_s, target)
    attrs = { subject: subject, title: title, body: body, path: path, created_at: Time.current,
              payload: { "actor_id" => actor.id, "target" => target } }
    note ? note.tap { it.update!(attrs) } : create!(user: user, kind: :comment, **attrs)
  end

  def self.with_others(name, others)
    others.zero? ? name : "#{name} and #{others} #{others == 1 ? 'other' : 'others'}"
  end

  def self.review!(project, reason:, gem: false)
    outcome = Outcome.for(project)
    review = project.hour_reviews.live.order(:created_at, :id).last
    approved = project.approved?
    record!(
      user: project.user, kind: :review, subject: project,
      title: "#{project.title} was #{approved ? 'approved' : 'rejected'}",
      body: reason.to_s.truncate(140).presence,
      path: routes.project_path(project),
      payload: { "verdict" => approved ? "approved" : "rejected",
                 "coins" => outcome&.coins.to_i, "paid" => outcome&.paid? || false,
                 "hours" => approved ? review&.approved_hours.to_f : 0.0,
                 "gem" => gem }
    )
  end

  def self.reward_released!(project)
    outcome = Outcome.for(project)
    where(user: project.user, kind: :review, subject: project).newest_first.first&.then do |note|
      note.update!(payload: note.payload.merge("coins" => outcome&.coins.to_i, "paid" => outcome&.paid? || false))
    end
  end

  def read? = read_at.present?

  def pinned? = kind.in?(PINNED_KINDS)

  def self.badge_count(user) = user.notifications.unread.unpinned.count + user.notifications.pinned.count

  # A row whose subject has gone, or been taken down, would only link to a 404.
  def showable?
    return true if subject_type.blank?
    return false if subject.nil?
    return false if (comment? || mention?) && subject.try(:mention_author)&.hidden_from_public?
    # Project's default scope hides deleted projects, so a devlog on one finds no project.
    devlog = subject.is_a?(DevlogComment) ? subject.devlog : subject
    return false if devlog.is_a?(Devlog) && devlog.project.nil?
    return false if like? && !subject.is_a?(Devlog) && !subject.publicly_viewable?

    !(subject.respond_to?(:deleted?) && subject.deleted?)
  end
end
