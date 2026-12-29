# frozen_string_literal: true

module Slack
  # Coin budget funded by shop orders for items flagged `funds_slack_drops`.
  # Donations can be turned off independently from requiring a funded budget for drops.
  class DropBudget
    class << self
      def donations_enabled?(setting = Setting.current)
        setting.slack_drop_donations_enabled?
      end

      def budget_enabled?(setting = Setting.current)
        setting.slack_drop_budget_enabled?
      end

      def balance(setting = Setting.current)
        setting.slack_drop_coin_balance.to_i
      end

      # Adds the configured daily allowance once per calendar day.
      def apply_daily_allowance!(setting, now: Time.current)
        amount = setting.slack_drop_daily_allowance.to_i
        return 0 if amount <= 0 || setting.slack_drop_allowance_granted_on == now.to_date

        setting.slack_drop_allowance_granted_on = now.to_date
        setting.slack_drop_coin_balance = setting.slack_drop_coin_balance.to_i + amount
        amount
      end

      def grant_daily_allowance!(now: Time.current)
        setting = Setting.current
        granted = 0
        Setting.transaction do
          setting.lock!
          granted = apply_daily_allowance!(setting, now: now)
          setting.save! if setting.changed?
        end
        Current.settings = nil
        granted
      end

      def add!(coins:)
        amount = coins.to_i
        return 0 if amount <= 0

        Setting.transaction do
          setting = Setting.current
          setting.lock!
          setting.update_columns(slack_drop_coin_balance: setting.slack_drop_coin_balance.to_i + amount)
        end
        Current.settings = nil
        amount
      end

      def credit!(coins:, source:)
        amount = coins.to_i
        return 0 if amount <= 0
        return 0 unless source.is_a?(ShopOrder)

        credited = Setting.transaction do
          setting = Setting.current
          setting.lock!
          next 0 unless donations_enabled?(setting)

          order = ShopOrder.lock.find(source.id)
          funded = order.slack_drop_funded_coins.to_i
          delta = amount - funded
          next 0 if delta <= 0

          order.update_columns(slack_drop_funded_coins: amount)
          setting.update_columns(
            slack_drop_coin_balance: setting.slack_drop_coin_balance.to_i + delta,
            slack_drop_total_donated: setting.slack_drop_total_donated.to_i + delta
          )
          delta
        end
        Current.settings = nil
        credited
      end

      def debit!(coins:, source:)
        amount = coins.to_i
        return 0 if amount <= 0
        return 0 unless source.is_a?(ShopOrder)

        debited = Setting.transaction do
          setting = Setting.current
          setting.lock!
          order = ShopOrder.lock.find(source.id)
          funded = order.slack_drop_funded_coins.to_i
          debit = [ funded, amount ].min
          next 0 if debit <= 0

          order.update_columns(slack_drop_funded_coins: funded - debit)
          setting.update_columns(
            slack_drop_coin_balance: setting.slack_drop_coin_balance.to_i - debit
          )
          debit
        end
        Current.settings = nil
        debited
      end

      # Reserve coins for a drop atomically. Returns :charged when coins were taken,
      # :free when no budget is required, or false when the balance is too low.
      def reserve!(coins:)
        amount = coins.to_i
        return :free if amount <= 0
        return :free unless budget_enabled?

        updated = Setting.where(singleton: Setting::SINGLETON)
                         .where("slack_drop_coin_balance >= ?", amount)
                         .update_all([ "slack_drop_coin_balance = slack_drop_coin_balance - ?", amount ])
        Current.settings = nil if updated.positive?
        updated == 1 ? :charged : false
      end

      def refund_reservation!(coins:)
        amount = coins.to_i
        return 0 if amount <= 0

        updated = Setting.where(singleton: Setting::SINGLETON)
                         .update_all([ "slack_drop_coin_balance = slack_drop_coin_balance + ?", amount ])
        Current.settings = nil if updated.positive?
        updated == 1 ? amount : 0
      end
    end
  end
end
