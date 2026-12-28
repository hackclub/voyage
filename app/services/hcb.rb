# frozen_string_literal: true

module Hcb
  class Error < StandardError; end
  class NotConnected < Error; end
  class RefreshRefused < Error; end
  # No answer, or a server error: HCB may or may not have done what was asked.
  class Unavailable < Error; end

  class Refused < Error
    attr_reader :status

    def initialize(status, message)
      @status = status
      super(message)
    end
  end

  FLAG = :hcb_card_grants

  def self.enabled? = Flipper.enabled?(FLAG)

  def self.config = Rails.application.config.hcb

  def self.configured? = config.client_id.present? && config.client_secret.present?

  def self.grant_url(hcb_id) = "#{config.base_url}/grants/#{hcb_id.delete_prefix('cdg_')}"
end
