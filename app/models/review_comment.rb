# frozen_string_literal: true

# A private comment on an approval or rejection, read only by the project's owner and reviewers.
# Mentioning is left out on purpose: it would send the text to any member named in it.
class ReviewComment < ApplicationRecord
  MAX_LENGTH = 2_000

  belongs_to :project_event
  belongs_to :author, class_name: "User"

  delegate :project, to: :project_event

  normalizes :body, with: ->(body) { body.match?(/\A[\p{Cf}[:space:]]*\z/) ? "" : StyledText.plain(body) }
  validates :body, presence: { message: "is empty." }, length: { maximum: MAX_LENGTH }

  scope :oldest_first, -> { order(:created_at, :id) }
  scope :with_authors, -> { includes(author: { avatar_attachment: :blob }) }

  # Threads where the owner wrote last and no reviewer has answered or dismissed it.
  scope :awaiting_reply, lambda {
    joins(:author, project_event: :project).merge(User.in_good_standing)
      .where(dismissed_at: nil).where("review_comments.author_id = projects.user_id")
      .where("NOT EXISTS (SELECT 1 FROM review_comments newer " \
             "WHERE newer.project_event_id = review_comments.project_event_id " \
             "AND (newer.created_at, newer.id) > (review_comments.created_at, review_comments.id))")
  }

  def by_owner? = author_id == project.user_id

  def awaiting_reply? = by_owner? && dismissed_at.nil?

  def removable_by?(someone) = someone.present? && (someone.id == author_id || someone.admin?)

  # True when the same person wrote the comment before this one within the hour and nobody has dealt with it yet.
  def follow_up?
    previous = project_event.review_comments.where.not(id: id).oldest_first.last
    previous.present? && previous.author_id == author_id && previous.dismissed_at.nil? &&
      previous.created_at > 1.hour.ago
  end

  def mentioned_ids = @mentioned_ids ||= Mentions.users_in(body).ids

  def recipients
    reviewer_ids = mentioned_ids
    if by_owner?
      reviewer_ids += [ project_event.actor_id, *project_event.review_comments.pluck(:author_id) ]
    end
    reviewers = User.reviewers.in_good_standing.where(id: reviewer_ids).where.not(id: [ author_id, project.user_id ])
    owner = User.in_good_standing.where(id: project.user_id).where.not(id: author_id)
    owner.to_a + reviewers.to_a
  end
end
