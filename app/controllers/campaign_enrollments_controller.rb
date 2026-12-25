# frozen_string_literal: true

class CampaignEnrollmentsController < ApplicationController
  def create
    campaign = Campaign.published.find(params.expect(:campaign_id))
    resuming = current_user.campaign_enrollments.parked.exists?(campaign: campaign)
    enrollment = CampaignEnrollment.start!(user: current_user, campaign: campaign)

    if enrollment.errors.any?
      redirect_to map_region_path(campaign.region_id),
                  alert: enrollment.errors.full_messages.to_sentence
    else
      found = Campaigns::Progress.collect_prizes!(enrollment)
      redirect_to map_region_path(campaign.region_id),
                  notice: [ "You #{resuming ? "resumed" : "joined"} #{campaign.title}!", *found ].join(" ")
    end
  end

  def pause
    enrollment = current_user.campaign_enrollments.find(params[:id])
    region = map_region_path(enrollment.campaign.region_id)

    if enrollment.pause!
      redirect_to region, notice: "#{enrollment.campaign.title} is paused and your progress is saved."
    else
      redirect_to region, alert: enrollment.errors.full_messages.to_sentence
    end
  end

  def choose_path
    enrollment = current_user.campaign_enrollments.find(params[:id])
    path = enrollment.campaign.paths.find(params.expect(:path_id))

    if enrollment.choose_path!(path)
      found = Campaigns::Progress.collect_prizes!(enrollment)
      redirect_to map_region_path(enrollment.campaign.region_id), notice: found.join(" ").presence
    else
      redirect_to map_region_path(enrollment.campaign.region_id),
                  alert: enrollment.errors.full_messages.to_sentence
    end
  end

  def claim_reward
    enrollment = current_user.campaign_enrollments.find(params[:id])
    campaign = enrollment.campaign

    unless current_user.address_on_file?
      return redirect_to map_region_path(campaign.region_id),
                         alert: "You have no shipping address. Add one to claim this reward."
    end

    enrollment.claim_reward! do
      ShopOrder.place_reward!(user: current_user, item: campaign.reward_item, user_note: params[:user_note],
                              admin_note: "Campaign reward: #{campaign.title}")
    end

    if enrollment.reward_order_id.present?
      redirect_to map_region_path(campaign.region_id),
                  notice: "Order ##{enrollment.reward_order_id} placed!"
    else
      redirect_to map_region_path(campaign.region_id),
                  alert: "There's no reward to claim right now."
    end
  end

  def decline_reward
    enrollment = current_user.campaign_enrollments.find(params[:id])

    enrollment.decline_reward!

    redirect_to map_region_path(enrollment.campaign.region_id)
  end
end
