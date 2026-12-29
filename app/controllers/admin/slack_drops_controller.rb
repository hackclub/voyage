# frozen_string_literal: true

module Admin
  class SlackDropsController < BaseController
    STATUSES = { "" => "All", "claimed" => "Claimed", "unclaimed" => "Unclaimed" }.freeze
    BEHAVIOR_FIELDS = %w[
      slack_drop_chatter_enabled slack_drop_reactions_enabled slack_drop_status_enabled
      slack_drop_donations_enabled slack_drop_budget_enabled slack_drop_daily_allowance
    ].freeze

    def index
      drops = SlackDrop.newest_first.includes(:claimed_by)
      drops = drops.where.not(claimed_at: nil) if params[:status] == "claimed"
      drops = drops.where(claimed_at: nil) if params[:status] == "unclaimed"
      @drops = paginate(drops, per: 50)

      @total = SlackDrop.count
      @claimed = SlackDrop.where.not(claimed_at: nil).count
      @coins_paid = LedgerEntry.slack_drop.sum(:coins)
      @active_huddles = SlackHuddle.active.order(:next_drop_at)
      @setting = Setting.current
      @behavior = Slack::DropBehavior.new
      @drops_today = SlackDrop.where(created_at: Time.current.all_day).count
      @disabled_users = paginate(User.where.not(slack_drops_disabled_at: nil).order(slack_drops_disabled_at: :desc),
                                 param: :disabled_page, per: 25)
    end

    def update_behavior
      setting = Setting.current
      attrs = params.fetch(:setting, {}).permit(*BEHAVIOR_FIELDS).to_h

      if setting.update(attrs)
        changes = AdminAction.diff(setting, BEHAVIOR_FIELDS)
        AdminAction.record(actor: current_user, target: setting, action: "settings.updated", changes: changes) if changes.any?
        redirect_to admin_slack_drops_path, notice: "Drop behavior saved."
      else
        redirect_to admin_slack_drops_path, alert: setting.errors.full_messages.to_sentence.presence || "Couldn't save behavior."
      end
    end

    def add_budget
      coins = Integer(params[:coins].to_s, exception: false).to_i
      if coins <= 0 || coins > 1_000_000
        redirect_to admin_slack_drops_path, alert: "Enter between 1 and 1,000,000 coins to add."
        return
      end

      Slack::DropBudget.add!(coins: coins)
      setting = Setting.current
      AdminAction.record(actor: current_user, target: setting, action: "settings.slack_drop_budget_added",
                         changes: { "coins" => coins.to_s,
                                    "balance" => Slack::DropBudget.balance(setting).to_s })
      redirect_to admin_slack_drops_path, notice: "Added #{coins} #{'coin'.pluralize(coins)} to the drop budget."
    end
  end
end
