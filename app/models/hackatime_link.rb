# frozen_string_literal: true

# Hackatime addresses projects by name rather than by id, so the name is the key.
# `counted_seconds` is a cache of time logged on or after the owning user's start date, never a lifetime total.
class HackatimeLink < ApplicationRecord
  include Hours

  belongs_to :project

  has_one :user, through: :project

  validates :hackatime_project_name, presence: true, length: { maximum: 255 },
            uniqueness: { scope: :project_id, case_sensitive: true,
                          message: "is already linked to this project" }
  validates :counted_seconds, numericality: { greater_than_or_equal_to: 0, only_integer: true }
  validate :not_linked_to_another_project
  before_destroy :keep_if_reviewed

  scope :stale, ->(older_than: 15.minutes.ago) {
    where(counted_at: nil).or(where(counted_at: ...older_than))
  }

  # Hackatime names this category with a space in it, and answers 0 for a name it does not know, so `ai_coding` reads as an honest zero rather than a miss.
  AI_CATEGORIES = [ "ai coding" ].freeze
  # Lowercased language names that the art-tool plugins send.
  ART_LANGUAGES = %w[aseprite blender figma].freeze
  # The categories those plugins send, used to find time a timelapse also recorded.
  ART_CATEGORIES = %w[designing modelling].freeze
  LAPSE_CATEGORIES = [ "timelapsing" ].freeze

  def counted_hours = hours(counted_seconds)

  # Null means Hackatime never said, which is not the same as no AI time.
  def ai_split_known? = ai_seconds.present?

  def ai_hours = hours(ai_seconds)

  def ai_share = counted_seconds.zero? ? 0.0 : (ai_seconds.to_i.to_f / counted_seconds)

  def never_counted? = counted_at.nil?

  # A freed name can be relinked to a new project whose first window restarts at the user's start date.
  def reviewed? = project.present? && project.hour_reviews.live.exists?

  private

  def keep_if_reviewed
    return unless reviewed?

    errors.add(:base, "#{hackatime_project_name} has approved hours on this project and can't be unlinked.")
    throw :abort
  end

  # The same Hackatime time must not be paid out through two projects.
  def not_linked_to_another_project
    return if project.nil? || hackatime_project_name.blank?

    other = HackatimeLink.joins(:project)
                         .where(projects: { user_id: project.user_id, deleted_at: nil })
                         .where.not(project_id: project.id)
                         .where(hackatime_project_name: hackatime_project_name)
                         .includes(:project).first
    return if other.nil?

    errors.add(:hackatime_project_name, "is already linked to #{other.project.title}")
  end
end
