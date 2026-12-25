# frozen_string_literal: true

module Campaigns
  module Progress
    # `approved_seconds:` is this review round's approved time, checked against a ship step's min_hours.
    # `kind:` is a list when one event can count for several kinds of step.
    # A ship approved before the member reached the step never counts toward it (`approved_at:`).
    # `enrollment:` is passed when the event belongs to the campaign that was active earlier, which may be paused now.
    def self.record!(user:, kind:, subject:, approved_seconds: nil, approved_at: nil,
                     enrollment: user.campaign_enrollments.active.first)
      return unless user.can_earn? && enrollment&.campaign&.published?

      step_done = nil

      enrollment.with_lock do
        step = enrollment.current_step
        break unless step && Array(kind).map(&:to_s).include?(step.kind)
        break if step.ship_project? && !step.counts_ship?(approved_seconds)
        break if step.arcade? && !step.counts_run?(subject)
        break if step.ship_project? && approved_at && approved_at < enrollment.step_opened_at(step)

        if step.circuit_streak?
          # The streak is worked out from the weeks, so a week paid out again after a revert still rechecks it.
          enrollment.step_actions.find_or_create_by!(kind: step.kind, subject: subject) { it.campaign_step = step }
        else
          begin
            enrollment.step_actions.create!(campaign_step: step, kind: step.kind, subject: subject)
          rescue ActiveRecord::RecordNotUnique
            break
          end
        end

        next if enrollment.progress_on(step) < step.requirement

        enrollment.step_completions.find_or_create_by!(campaign_step: step)
        step_done = step
      end

      return nil if step_done.nil?

      extra = reward_step!(enrollment, step_done) + collect_prizes!(enrollment)
      campaign_done = enrollment.with_lock do
        next false if enrollment.completed? || enrollment.current_step || enrollment.at_fork?

        enrollment.update!(status: :completed, completed_at: Time.current)
      end
      if campaign_done && enrollment.ships_cleared?
        reward!(enrollment, extra: extra)
      elsif campaign_done
        Notices.campaign_complete(enrollment, extra: extra, held: true)
      else
        Notices.campaign_step(enrollment, step_done, next_step: enrollment.current_step,
                                                     fork: enrollment.at_fork?, extra: extra)
      end

      nil
    rescue StandardError => error
      Rails.error.report(error, handled: true)
      nil
    end

    # Completes every prize step before the member's current step and pays it out.
    def self.collect_prizes!(enrollment)
      return [] unless enrollment.user.can_earn?

      steps = enrollment.with_lock do
        current = enrollment.current_step
        route = enrollment.at_fork? ? enrollment.campaign.steps_before_fork : enrollment.route
        reached = current ? route.take_while { it != current } : route
        done_ids = enrollment.step_completions.pluck(:campaign_step_id)
        reached.select { it.prize? && done_ids.exclude?(it.id) }
               .each { enrollment.step_completions.create!(campaign_step: it) }
      end
      # A prize step that only paid coins holds nothing since steps stopped paying them.
      steps.select(&:rewarding?).flat_map { [ prize_line(it), *reward_step!(enrollment, it) ] }
    end

    def self.prize_line(step)
      if step.prize_item_id
        "You found a prize on the trail: #{step.descriptor}. Claim it on the map."
      else
        "You found a prize on the trail: #{step.descriptor}. It's already in your account."
      end
    end

    # Coins and gems go through `grant!`, whose dedup index keeps a step from paying twice; the unlock row is unique too.
    def self.reward_step!(enrollment, step)
      return [] unless step.rewarding?

      user = enrollment.user
      Notices.standing_change(user) do
        if step.coins.positive? || step.gems.positive?
          LedgerEntry.grant!(user: user, kind: :campaign_step_completed, source: step,
                             coins: step.coins, gems: step.gems)
        end
        if (prize = step.prize_entry)&.sticker?
          user.sticker_grants.create_or_find_by!(key: prize.key) { it.source = step }
        elsif prize
          user.unlocks.find_or_create_by!(kind: prize.kind, key: prize.key) { |unlock| unlock.source = step }
        end
      end
    end

    # `grant!`'s dedup index is the idempotency anchor: a nil entry means this campaign already paid out.
    def self.reward!(enrollment, extra: [])
      campaign = enrollment.campaign
      user = enrollment.user

      paid = false
      extra += Notices.standing_change(user) do
        entry = LedgerEntry.grant!(user: user, kind: :campaign_completed,
                                   source: campaign, coins: 0, gems: campaign.gem_reward)
        next if entry.nil?

        paid = true
        user.badges.find_or_create_by!(key: campaign.badge_key)
        if Stickers.find(campaign.reward_sticker)
          user.sticker_grants.create_or_find_by!(key: campaign.reward_sticker) { it.source = campaign }
        end
      end

      Notices.campaign_complete(enrollment, extra: extra) if paid
    end

    # Called when a project's fraud check passes; a parked or later campaign may be the one waiting.
    def self.release_held_rewards!(user)
      return unless user.can_earn?

      user.campaign_enrollments.completed.where(reward_review_at: nil).includes(:campaign).each do |enrollment|
        reward!(enrollment) if enrollment.reward_held? && enrollment.ships_cleared?
      end
    rescue StandardError => error
      Rails.error.report(error, handled: true)
    end

    REVIEW_REASON = "Put back on hold for an admin to review."

    # Called when a round's payout is taken back; a paid reward that round counted toward goes back on hold.
    # Older actions name the project, not the round.
    def self.hold_rewards_for!(project, round:)
      enrollment_ids = CampaignStepAction.where(kind: CampaignStep.kinds[:ship_project],
                                                subject: [ project, round ].compact)
                                         .select(:campaign_enrollment_id)
      CampaignEnrollment.completed.where(id: enrollment_ids).includes(:campaign, :user).each { hold_reward!(it) }
    rescue StandardError => error
      Rails.error.report(error, handled: true)
    end

    def self.hold_reward!(enrollment)
      campaign = enrollment.campaign
      user = enrollment.user

      held = enrollment.with_lock do
        next false if enrollment.reward_in_review? || !enrollment.reward_paid?

        entry = LedgerEntry.campaign_completed.where(user: user, source: campaign).order(:generation).last
        LedgerEntry.reverse!(entry, actor: nil, reason: REVIEW_REASON)
        user.badges.where(key: campaign.badge_key).destroy_all
        user.sticker_grants.where(key: campaign.reward_sticker, source: campaign).destroy_all if campaign.reward_sticker
        enrollment.update!(reward_review_at: Time.current)
        true
      end
      return unless held

      enrollment.reward_order&.hold!(actor: nil, reason: REVIEW_REASON)
      Notices.campaign_reward_held(enrollment)
    end

    def self.release_reviewed_reward!(enrollment)
      enrollment.update!(reward_review_at: nil)
      reward!(enrollment)
    end
  end
end
