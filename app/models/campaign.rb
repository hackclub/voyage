# frozen_string_literal: true

# Publishing requires the full reward set so a participant can never finish a campaign that has nothing to hand out.
class Campaign < ApplicationRecord
  include NpcPortrait

  RARITIES = { common: 0, rare: 1, legendary: 2 }.freeze
  MAX_STEP_GEMS = 10

  enum :badge_rarity, RARITIES, validate: true, prefix: :badge

  has_many :steps, -> { order(:position) }, class_name: "CampaignStep",
           dependent: :destroy, inverse_of: :campaign
  has_many :paths, -> { order(:position) }, class_name: "CampaignPath",
           dependent: :destroy, inverse_of: :campaign
  has_many :enrollments, class_name: "CampaignEnrollment", dependent: :restrict_with_error,
           inverse_of: :campaign
  belongs_to :reward_item, class_name: "ShopItem", optional: true

  accepts_nested_attributes_for :steps, allow_destroy: true,
                                reject_if: ->(attrs) { attrs["descriptor"].blank? && attrs["kind"].blank? }
  accepts_nested_attributes_for :paths, allow_destroy: true,
                                reject_if: ->(attrs) { attrs.values_at("key", "name", "description").all?(&:blank?) }

  validates :title, presence: true, length: { maximum: 120 }
  validates :description, presence: true
  validates :gem_reward, numericality: { in: 0..10, only_integer: true }
  normalizes :reward_sticker, with: -> { it.presence }
  validates :reward_sticker, inclusion: { in: ->(_) { Stickers.special_keys } }, allow_nil: true
  validates :region_id, uniqueness: true,
            inclusion: { in: ->(_) { WorldMap::STATES.map { |s| s["id"] } } }
  validate :step_positions_distinct
  validate :steps_stay_while_people_are_enrolled
  validate :fork_is_one_block
  validate :removed_paths_are_empty
  validate :stays_publishable, if: -> { published? && !published_at_changed? }
  validate :step_rewards_within_limits, if: :step_rewards_changed?

  before_validation :link_steps_to_paths
  before_save :free_moved_path_positions

  scope :published, -> { where.not(published_at: nil) }

  # Merch fields edited on the campaign form write through to a hidden ShopItem the reward order is later placed against.
  attr_accessor :merch_name, :merch_description, :merch_image, :merch_fulfilment_instructions

  def published? = published_at.present?

  def region = WorldMap::STATES.find { |s| s["id"] == region_id }

  def region_name = region&.fetch("name", nil) || "Region #{region_id}"

  # Published campaigns in unlock order, up to and including the first one the user hasn't completed.
  # A campaign the user has already started stays open even if an earlier one was published after.
  def self.unlocked_for(user, campaigns = published.to_a)
    ordered = campaigns.sort_by { |campaign| WorldMap.unlock_rank(campaign.region_id) }
    return ordered.first(1) if user.nil?

    enrollments = user.campaign_enrollments.where(campaign_id: ordered.map(&:id)).index_by(&:campaign_id)
    blocked = false
    ordered.select do |campaign|
      enrollment = enrollments[campaign.id]
      open = !blocked || enrollment.present?
      blocked ||= !enrollment&.completed?
      open
    end
  end

  def unlocked_for?(user) = Campaign.unlocked_for(user).include?(self)

  def badge_key = "campaign_#{id}"

  def badge_entry
    Badges::Entry.new(
      key: badge_key,
      name: badge_name.presence || "#{title} Campaign",
      condition: "Finish every step of #{title}.",
      rarity: badge_rarity.to_sym,
      glyph: badge_glyph.presence || "✦",
      earned: ->(user) { enrollments.completed.exists?(user: user) },
      progress: ->(user) do
        enrollment = enrollments.find_by(user: user)
        [ enrollment&.step_completions&.count.to_i, route_for(enrollment).size ]
      end
    )
  end

  def forked? = paths.any?

  def shared_steps = steps.reject(&:campaign_path_id)

  def steps_before_fork = steps.take_while { |step| step.campaign_path_id.nil? }

  def steps_after_fork = steps.drop_while { |step| step.campaign_path_id.nil? }.drop_while(&:campaign_path_id)

  def steps_on(path) = steps.select { |step| step.campaign_path_id == path.id }

  # The steps one member walks: shared steps, the given path's steps in the fork's place, shared steps again.
  def route(path)
    return steps.to_a if path.nil? && !forked?

    path ||= paths.first
    steps_before_fork + steps_on(path) + steps_after_fork
  end

  def route_for(enrollment) = route(enrollment&.path)

  def started_count = enrollments.count

  def completed_count = enrollments.completed.count

  def publish!
    publish_problems.each { errors.add(:base, it) }
    return false if errors.any?

    update!(published_at: Time.current)
  end

  def unpublish! = update!(published_at: nil)

  # Reads the form's unsaved state: removed rows are skipped and steps are matched to paths by object, since new paths have no id yet.
  def publish_problems
    kept_paths = paths.reject(&:marked_for_destruction?)
    kept_steps = steps.reject(&:marked_for_destruction?)
    on = ->(path) { kept_steps.select { |step| step.path == path } }
    ships = kept_steps.reject(&:path).count(&:ship_project?)
    ships += kept_paths.map { |path| on.(path).count(&:ship_project?) }.min if kept_paths.any?

    problems = []
    problems << "A fork needs at least two paths." if kept_paths.size == 1
    problems << "It needs at least one ship-a-project step on every path." if ships < 1
    problems << "Every path needs at least one step." if kept_paths.any? { |path| on.(path).empty? }
    problems << "It needs a badge name and glyph." if badge_name.blank? || badge_glyph.blank?
    problems << "It needs a merch reward with a picture." if reward_item.nil? || !reward_item.pictured?
    # A member without the flag could never finish the step, and a step with people on it can't be removed.
    if kept_steps.any?(&:arcade?) && !Flipper.enabled?(:fairgrounds)
      problems << "Its Fairgrounds steps need the fairgrounds flag turned on for everyone."
    end
    problems
  end
  private :publish_problems

  def stays_publishable
    publish_problems.each { errors.add(:base, "It's published, so #{it[0].downcase}#{it[1..]}") }
  end
  private :stays_publishable

  def step_rewards_changed?
    steps.any? do |step|
      next false if step.marked_for_destruction?

      step.gems_changed? || step.campaign_path_id_changed?
    end
  end
  private :step_rewards_changed?

  # Reads the form's unsaved state, like publish_problems: one member walks the shared steps and one path.
  def step_rewards_within_limits
    kept = steps.reject(&:marked_for_destruction?)
    on_paths = kept.select(&:path).group_by(&:path).values.map { |path_steps| path_steps.sum(&:gems) }
    total = kept.reject(&:path).sum(&:gems) + (on_paths.max || 0)
    return if total <= MAX_STEP_GEMS

    errors.add(:base, "Step gems can't exceed #{MAX_STEP_GEMS} for the shared steps plus the costliest path " \
                      "(currently #{total}).")
  end
  private :step_rewards_within_limits

  def step_positions_distinct
    positions = steps.reject(&:marked_for_destruction?).map(&:position)
    errors.add(:base, "Steps can't share a position.") if positions.uniq.length != positions.length
  end
  private :step_positions_distinct

  # Path steps must sit together in position order, so every route is shared, one path, shared.
  def fork_is_one_block
    kept = steps.reject(&:marked_for_destruction?).sort_by(&:position)
    forked = kept.map { |step| step.path.present? }
    return unless forked.drop_while(&:!).drop_while(&:itself).any?

    errors.add(:base, "Path steps have to be next to each other, between the shared steps.")
  end
  private :fork_is_one_block

  # The nested form destroys paths with destroy!, which would raise on a path that still has steps or enrollments.
  def removed_paths_are_empty
    kept = steps.reject(&:marked_for_destruction?)
    paths.select(&:marked_for_destruction?).each do |path|
      next unless kept.any? { |step| step.path == path } || path.enrollments.exists?

      errors.add(:base, "#{path.name} can't be removed while it has steps or members.")
    end
  end
  private :removed_paths_are_empty

  # The nested form destroys steps with destroy!, so the step's own before_destroy would raise instead of showing an error.
  def steps_stay_while_people_are_enrolled
    removing = (steps.select(&:marked_for_destruction?) + paths.select(&:marked_for_destruction?))
    return unless removing.any? && enrollments.where.not(status: :completed).exists?

    names = removing.map { it.is_a?(CampaignPath) ? it.name : it.descriptor_was.presence || it.descriptor }
    errors.add(:base, "#{names.to_sentence} can't be removed while people are on this campaign.")
  end
  private :steps_stay_while_people_are_enrolled

  # A step saves its new path before the paths association does, and that path then saves its other new steps
  # before the steps association does. A built record only picks up the campaign's id on save when the campaign
  # was assigned through the writer. Removed steps are skipped because inverse_of would put them back in
  # path.steps and the path's restrict check would refuse the delete.
  def link_steps_to_paths
    paths.each { |path| path.campaign = self if path.new_record? }
    steps.each do |step|
      step.campaign = self if step.new_record?
      next if step.path_key.nil? || step.marked_for_destruction?

      step.path = step.path_key.empty? ? nil : paths.find { |path| path.key == step.path_key }
    end
  end
  private :link_steps_to_paths

  # campaign_paths has a unique (campaign_id, position) index and rows save one at a time, so a swap
  # or a removal would collide halfway through.
  def free_moved_path_positions
    moving = paths.select { |path| path.persisted? && (path.position_changed? || path.marked_for_destruction?) }
    CampaignPath.where(id: moving.map(&:id)).update_all("position = position + 1000") if moving.any?
  end
  private :free_moved_path_positions

  def save_reward_item!
    return if merch_name.blank? && merch_description.blank? &&
              merch_image.blank? && merch_fulfilment_instructions.blank?

    item = reward_item || build_reward_item(status: :campaign_only, gem_cost: 0)
    item.name = merch_name if merch_name.present?
    item.description = merch_description if merch_description.present?
    item.fulfilment_instructions = merch_fulfilment_instructions if merch_fulfilment_instructions.present?
    item.image.attach(merch_image) if merch_image.present?
    item.save!
    update!(reward_item: item) if reward_item_id != item.id
  end
end
