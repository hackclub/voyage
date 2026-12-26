# frozen_string_literal: true

# Users here are minors, so the page owner must be able to remove a comment without going through staff — hence removable_by? below.
class ProfileComment < ApplicationRecord
  include Mentioning

  belongs_to :user
  belongs_to :author, class_name: "User"
  has_many :likes, as: :likeable, dependent: :destroy

  normalizes :body, with: ->(body) { body.match?(/\A[\p{Cf}[:space:]]*\z/) ? "" : StyledText.plain(body) }
  validates :body, presence: { message: "is empty." },
            length: { maximum: 500 }
  # A page nobody can read shouldn't be writable either, or a hidden page becomes a private inbox.
  validate :the_page_is_readable, on: :create

  after_create_commit -> {
    Campaigns::Progress.record!(user: author, kind: :comment_on_profile, subject: user)
  }, unless: -> { author == user }

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :by_authors_in_good_standing, -> { joins(:author).merge(User.in_good_standing) }

  def removable_by?(someone)
    return false if someone.blank?

    someone == author || someone == user || someone.can_review?
  end

  def mention_author = author

  def publicly_viewable? = user.profile_visible? && !author.hidden_from_public?

  def mention_path = Notification.routes.profile_path(user.username, anchor: "profile_comment_#{id}")

  private

  def the_page_is_readable
    errors.add(:base, "That page isn't accepting notes.") unless user&.profile_visible?
  end
end
