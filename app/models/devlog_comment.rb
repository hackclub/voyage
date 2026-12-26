# frozen_string_literal: true

# Users here are minors, so the project owner can remove a comment without going through staff.
class DevlogComment < ApplicationRecord
  include Mentioning

  belongs_to :devlog
  belongs_to :author, class_name: "User"
  has_many :likes, as: :likeable, dependent: :destroy

  attr_accessor :removed_by

  normalizes :body, with: ->(body) { body.match?(/\A[\p{Cf}[:space:]]*\z/) ? "" : StyledText.plain(body) }
  validates :body, presence: { message: "is empty." },
            length: { maximum: 500 }
  validate :the_page_is_readable, on: :create

  after_create_commit -> {
    Campaigns::Progress.record!(user: author, kind: :comment_on_project, subject: devlog.project)
    Quests::Weekly.settle!(author)
  }, unless: -> { author == devlog.user }
  after_destroy_commit -> { Quests::Weekly.unsettle!(author, at: created_at) },
                       if: -> { removed_by == author && author != devlog.user }

  scope :newest_first, -> { order(created_at: :desc, id: :desc) }
  scope :oldest_first, -> { order(:created_at, :id) }
  scope :by_authors_in_good_standing, -> { joins(:author).merge(User.in_good_standing) }

  def removable_by?(someone)
    return false if someone.blank?

    someone.id == author_id || someone.id == devlog.user_id || someone.can_review?
  end

  def mention_author = author

  def publicly_viewable? = devlog.publicly_viewable? && !author.hidden_from_public?

  def mention_path
    project = devlog.project
    Notification.routes.project_path(project, anchor: "devlog_comment_#{id}")
  end

  private

  def the_page_is_readable
    errors.add(:base, "You can't comment on this project.") unless devlog&.project&.publicly_viewable?
  end
end
