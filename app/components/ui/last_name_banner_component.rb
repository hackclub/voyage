# frozen_string_literal: true

module Ui
  # The name is refreshed from the provider at every sign-in, so fixing it there clears this banner.
  class LastNameBannerComponent < BaseComponent
    def initialize(user:, inline: false)
      @user = user
      @inline = inline
    end

    def render? = user.present? && user.onboarded? && user.last_name_incomplete?

    private

    attr_reader :user, :inline

    def dialog_id = inline ? "project-last-name-dialog" : "last-name-dialog"

    def profile_url = "#{Rails.application.config.hack_club_auth.base_url}/identity/edit"

    def profile_host = URI(profile_url).host
  end
end
