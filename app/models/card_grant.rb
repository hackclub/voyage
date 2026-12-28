# frozen_string_literal: true

# A member's HCB grant for one shop item. Later orders of the item top up the open grant, whatever the item is called by then.
class CardGrant < ApplicationRecord
  MAX_CENTS = 1_000_000
  PURPOSE_LENGTH = 30
  DESCRIPTION_LENGTH = 2_000
  MIN_TRUST_SCORE = 8

  LOW_SCORE = "One of the buyer's projects scored below #{MIN_TRUST_SCORE} on its fraud check."
  FLAGGED = "One of the buyer's projects was flagged for admin review."
  NO_SCORE = "None of the buyer's projects has a fraud score."
  NO_HACKATIME = "Hackatime isn't connected, so we can't check for a ban."

  PRE_AUTHORIZATION = "Before the card works, open the grant on HCB and submit a link to the product you want, " \
                      "plus screenshots of your cart. You can use the card once HCB approves it."
  MISUSE = "If you misuse the grant, you can be blacklisted from Hack Club programs."

  belongs_to :user
  belongs_to :shop_item
  has_many :payouts, class_name: "CardGrantPayout", dependent: :restrict_with_error

  scope :open, -> { where(closed_at: nil) }

  # Deleted projects count too, so deleting a flagged project doesn't clear its owner.
  def self.risks_for(user)
    projects = Project.including_deleted.where(user_id: user.id)
    flagged = projects.where.not(flagged_at: nil).exists? ||
              ProjectEvent.flagged.where(project_id: projects.select(:id)).exists?

    [ (ShopOrder::FAILED_INTEGRITY if projects.integrity_failed.exists?),
      (LOW_SCORE if projects.where(lowest_trust_score: ...MIN_TRUST_SCORE).exists?),
      (FLAGGED if flagged),
      (NO_SCORE if projects.where.not(lowest_trust_score: nil).none?),
      (NO_HACKATIME unless user.hackatime_connected?) ].compact
  end

  # The item ID at the end finds the grant again if HCB's answer to the create is lost.
  def self.purpose_for(item)
    suffix = purpose_suffix(item)
    "#{item.name.squish.truncate(PURPOSE_LENGTH - suffix.length, omission: '…')}#{suffix}"
  end

  def self.purpose_suffix(item) = " (##{item.id})"

  def self.instructions_for(item)
    reminder = "This is your Voyage reward for \"#{item.name}\". Please only spend it on what the grant is for. " \
               "You're expected to upload a receipt to HCB, Hack Club's fiscal sponsorship platform, " \
               "for every purchase. #{MISUSE}"
    [ item.description.to_s.strip.truncate(DESCRIPTION_LENGTH).presence, reminder,
      (PRE_AUTHORIZATION if item.pre_authorization_required?) ].compact.join("\n\n")
  end

  def self.invite_message_for(item)
    [ "Here's your Voyage reward for \"#{item.name}\". Please upload a receipt to HCB, " \
      "Hack Club's fiscal sponsorship platform, for every purchase. #{MISUSE}",
      (PRE_AUTHORIZATION if item.pre_authorization_required?) ].compact.join("\n\n")
  end

  def self.dollars(cents) = ActiveSupport::NumberHelper.number_to_currency(cents / 100r)

  def url = (Hcb.grant_url(hcb_id) if hcb_id)
end
