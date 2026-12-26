# frozen_string_literal: true

# Kept apart from `likes`: boats expire, and a boat like must never pay coins.
class MessageBoatLike < ApplicationRecord
  belongs_to :message_boat, counter_cache: :likes_count
  belongs_to :user

  validate :not_own_boat
  validate :boat_is_afloat, on: :create

  private

  def not_own_boat
    errors.add(:base, "You can't like your own boat.") if message_boat && user == message_boat.user
  end

  def boat_is_afloat
    errors.add(:base, "That boat has sailed.") unless message_boat&.afloat?
  end
end
