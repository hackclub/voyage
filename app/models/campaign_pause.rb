# frozen_string_literal: true

# One stretch during which an enrollment wasn't the member's active campaign; `ended_at` is nil until they resume it.
class CampaignPause < ApplicationRecord
  belongs_to :campaign_enrollment, inverse_of: :pauses

  def cover?(time) = started_at <= time && (ended_at.nil? || time < ended_at)
end
