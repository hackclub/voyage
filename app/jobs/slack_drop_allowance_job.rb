# frozen_string_literal: true

class SlackDropAllowanceJob < ApplicationJob
  queue_as :default

  def perform
    Slack::DropBudget.grant_daily_allowance!
  end
end
