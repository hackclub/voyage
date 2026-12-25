# frozen_string_literal: true

class CampaignSummaryComponent < Ui::BaseComponent
  ROUTE_GAP = 36

  def initialize(user:, **options)
    @user = user
    @options = options
  end

  def render? = enrollment.present? || campaigns.any?

  private

  attr_reader :user

  def enrollment
    return @enrollment if defined?(@enrollment)

    enrollments = user.campaign_enrollments.includes(:path, campaign: [ :steps, :paths ])
    @enrollment = enrollments.completed.detect(&:reward_pending?) ||
                  enrollments.active.detect { |e| e.campaign.published? } ||
                  (enrollments.completed.detect(&:reward_held?) if enrollments.parked.none?)
  end

  def campaign = enrollment.campaign

  def campaigns
    @campaigns ||= Campaign.where.not(id: user.campaign_enrollments.completed.select(:campaign_id)).in_story_order
  end

  def steps = @steps ||= campaign.route_for(enrollment)

  def current_step = defined?(@current_step) ? @current_step : (@current_step = enrollment.current_step)

  def at_fork? = enrollment.active? && enrollment.at_fork?

  def step_number = current_step ? steps.index(current_step) + 1 : done_count

  def done_count
    return steps.index(current_step) if current_step
    return campaign.steps_before_fork.size if at_fork?

    steps.length
  end

  def route_x(index) = 8 + (index * ROUTE_GAP)

  def route_trail
    hops = (steps.size - 1).times.map { |i| "q#{ROUTE_GAP / 2} #{i.even? ? -9 : 9} #{ROUTE_GAP} 0" }
    "M8 14#{hops.join}"
  end

  def route_stop(index)
    x = route_x(index)
    return "M#{x} 6l2.5 5.5 6 .5-4.5 4 1.5 6-5.5-3.5-5.5 3.5 1.5-6-4.5-4 6-.5z" if index == steps.size - 1

    index.even? ? "M#{x} 9c3 0 5 2 5 5s-2 5-5 5-5-2-5-5 2-5 5-5z" : "M#{x} 9.5c3-.5 4.5 2 4.5 4.5s-2 5-4.5 5-5-2.5-5-5 2.5-4.5 5-4.5z"
  end

  def wrapper_attrs = merge_attrs("campaign-summary home-row", @options)
end
