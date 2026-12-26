# frozen_string_literal: true

# One reaction per member per record. The five kinds after `like` are the map's emotes.
class Like < Socialization::ActiveRecordStores::Like
  LIKEABLE_TYPES = %w[Devlog DevlogComment ProfileComment].freeze

  enum :kind, { like: 0, yay: 1, tw_sparkling_heart: 2, heavysob: 3, upvote: 4, peefest: 5 },
       scopes: false, instance_methods: false, validate: true

  validates :likeable_type, inclusion: { in: LIKEABLE_TYPES }
  validate :not_own_thing
  validate :the_target_is_visible, on: :create

  after_create_commit :notify_owner
  # Reactions on comments don't count: only a devlog pays the weekly quest or moves a campaign.
  after_create_commit -> { Quests::Weekly.settle!(liker) }, if: :on_devlog?
  after_create_commit -> { Campaigns::Progress.record!(user: liker, kind: :like_devlog, subject: likeable) }, if: :on_devlog?
  # Only the liker's own unlike takes the coin back; an owner deleting the devlog shouldn't cost the liker.
  after_destroy_commit -> { Quests::Weekly.unsettle!(liker, at: created_at) },
                       if: -> { on_devlog? && !destroyed_by_association }

  def self.react!(liker, likeable, kind)
    existing = find_by(liker: liker, likeable: likeable)
    return existing.tap { it.update!(kind: kind) } if existing

    transaction(requires_new: true) { create!(liker: liker, likeable: likeable, kind: kind) }
  rescue ActiveRecord::RecordNotUnique
    find_by!(liker: liker, likeable: likeable).tap { it.update!(kind: kind) }
  end

  private

  def on_devlog? = likeable_type == "Devlog"

  def notify_owner
    path = on_devlog? ? Notification.routes.devlog_link_path(likeable) : likeable.mention_path
    target = on_devlog? ? "devlog for #{likeable.project.title}" : "comment"
    Notification.batch!(user: likeable.mention_author, kind: :like, subject: likeable, actor: liker, path: path) do |others|
      "#{Notification.with_others(liker.display_name, others)} reacted to your #{target}"
    end
  end

  def not_own_thing
    return if liker.blank? || likeable.blank?
    return unless liker == likeable.mention_author

    errors.add(:base, "You can't react to your own #{on_devlog? ? 'devlog' : 'comment'}.")
  end

  def the_target_is_visible
    errors.add(:base, "That page isn't available.") unless likeable&.publicly_viewable?
  end
end
