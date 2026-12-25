# frozen_string_literal: true

# A partial unique index guarantees at most one active enrollment per user; parking keeps the progress rows so switching back resumes.
class CampaignEnrollment < ApplicationRecord
  include RewardClaim

  belongs_to :campaign, inverse_of: :enrollments
  belongs_to :user
  belongs_to :path, class_name: "CampaignPath", foreign_key: :campaign_path_id, optional: true,
             inverse_of: :enrollments

  has_many :step_actions, class_name: "CampaignStepAction", dependent: :destroy,
           inverse_of: :campaign_enrollment
  has_many :step_completions, class_name: "CampaignStepCompletion", dependent: :destroy,
           inverse_of: :campaign_enrollment
  has_many :pauses, class_name: "CampaignPause", dependent: :destroy, inverse_of: :campaign_enrollment

  enum :status, { active: 0, parked: 1, completed: 2 }, validate: true

  validates :user_id, uniqueness: { scope: :campaign_id }

  def self.start!(user:, campaign:)
    enrollment = nil

    user.with_lock do
      enrollment = find_or_initialize_by(user: user, campaign: campaign)

      unless campaign.published?
        enrollment.errors.add(:base, "That campaign isn't open.")
        break
      end
      unless user.can_earn?
        enrollment.errors.add(:base, user.suspended? ? "Your account is suspended, so you can't start a campaign." :
                                                       "You're over 18, so you can't start a campaign.")
        break
      end
      if enrollment.completed?
        enrollment.errors.add(:base, "You've already beaten this campaign.")
        break
      end
      # A fresh record defaults to active, so persisted? is what separates "already running" from "not started yet".
      break if enrollment.persisted? && enrollment.active?

      user.campaign_enrollments.active.where.not(campaign: campaign).each(&:park!)
      enrollment.pauses.where(ended_at: nil).update_all(ended_at: Time.current) if enrollment.persisted?
      enrollment.status = :active
      enrollment.started_at ||= Time.current
      enrollment.save!
    end

    enrollment
  rescue ActiveRecord::RecordNotUnique
    retry
  end

  # The user's unfinished enrollment that was active at `time`, whatever is active now.
  def self.active_at(user, time)
    user.campaign_enrollments.not_completed.includes(:pauses)
        .find { |enrollment| enrollment.started_at <= time && !enrollment.paused_at?(time) }
  end

  def pause!
    user.with_lock { errors.add(:base, "#{campaign.title} isn't your active campaign.") unless park! }
    errors.none?
  end

  def park!
    with_lock do
      next false unless active?

      pauses.create!(started_at: Time.current)
      update!(status: :parked)
    end
  end

  def paused_at?(time) = pauses.any? { it.cover?(time) }

  def route = campaign ? campaign.route_for(self) : []

  # First route step without a completion row, derived rather than stored, so an admin reordering steps cannot strand anybody.
  # Nil while the member stands at the fork, since no path's steps are theirs yet. Prize steps are never current.
  def current_step
    return nil if at_fork?

    done_ids = step_completions.pluck(:campaign_step_id)
    route.find { |step| !step.prize? && done_ids.exclude?(step.id) }
  end

  def at_fork?
    return false if campaign.nil? || path.present? || !campaign.forked?

    done_ids = step_completions.pluck(:campaign_step_id)
    campaign.steps_before_fork.all? { |step| step.prize? || done_ids.include?(step.id) }
  end

  # A path is fixed once a step on it is done; before that the member can still change their mind.
  def path_locked?
    path.present? && step_completions.where(campaign_step_id: campaign.steps_on(path).map(&:id)).exists?
  end

  def choose_path!(new_path)
    with_lock do
      if new_path.campaign_id != campaign_id
        errors.add(:base, "That path belongs to a different campaign.")
      elsif completed?
        errors.add(:base, "You've already beaten this campaign.")
      elsif path_locked? && path != new_path
        errors.add(:base, "You've finished a step on #{path.name}, so you can't switch paths.")
      else
        update!(path: new_path)
      end
    end
    errors.none?
  end

  def done?(step) = step_completions.exists?(campaign_step: step)

  def progress_on(step)
    return live_ship_actions(step).count if step.ship_project?
    return step_actions.where(campaign_step: step).count unless step.circuit_streak?
    return step.requirement if done?(step)

    circuit_streak_on(step)
  end

  # A reverted round stops counting, so a revert and reship isn't two ships. Older actions name the project.
  def live_ship_actions(step)
    actions = step_actions.where(campaign_step: step)
    actions.where.not(subject_type: "HourReview")
           .or(actions.where(subject_type: "HourReview", subject_id: HourReview.live.select(:id)))
  end

  # Mirrors Circuit#recount_streak!: pending weeks are skipped, and so are weeks that ended during a pause.
  def circuit_streak_on(step)
    opened_at = step_opened_at(step)
    weeks = CircuitWeek.ended
                       .where(id: CircuitWeekMember.counted.where(user_id: user_id).select(:circuit_week_id))
                       .where(starts_on: (opened_at.utc.to_date - 7)..)
                       .includes(:members).newest_first.to_a
                       .select { it.ends_at > opened_at && !paused_at?(it.ends_at) }

    streak = 0
    expected = nil
    weeks.group_by(&:starts_on).each do |starts_on, same_week|
      expected -= 7 while expected && expected > starts_on && paused_at?((expected + 7).in_time_zone("UTC"))
      break if expected && starts_on != expected

      expected = starts_on - 7
      if same_week.any? { it.completed? && it.members.count(&:counted?) >= step.min_members }
        streak += 1
      elsif same_week.none?(&:pending?)
        break
      end
    end
    streak
  end

  def step_opened_at(step)
    earlier = route.take_while { it != step }.reject(&:prize?).map(&:id)
    step_completions.where(campaign_step_id: earlier).maximum(:created_at) || started_at || created_at
  end

  def reward_offered? = completed? && reward_paid?

  def reward_paid? = LedgerEntry.paid?(user: user, kind: :campaign_completed, source: campaign)

  def reward_held? = completed? && !reward_paid?

  # Set when a counted ship loses its payout after the reward was paid; only an admin pays it again.
  def reward_in_review? = reward_review_at.present?

  # Ship steps count at approval, but the final reward waits until enough counted ships pass the fraud check.
  def ships_cleared?
    route.select(&:ship_project?).all? do |step|
      live_ship_actions(step).includes(:subject).count { ship_cleared?(it.subject, step) } >= step.requirement
    end
  end

  private

  def ship_cleared?(subject, step)
    case subject
    when HourReview
      project = subject.project
      held = project.awaiting_release? && project.hour_reviews.live.newest_first.first == subject
      !held && step.counts_ship?(subject.approved_seconds)
    when Project then !subject.awaiting_release?
    else false
    end
  end
end
