# frozen_string_literal: true

class AddCardGrantFields < ActiveRecord::Migration[8.1]
  def up
    add_column :shop_items, :card_grant_cents, :integer
    add_column :shop_items, :merchant_ids, :string, array: true, default: [], null: false
    add_column :shop_items, :pre_authorization_required, :boolean, default: false, null: false
    add_column :shop_orders, :card_grant_cents, :integer
    add_column :projects, :lowest_trust_score, :integer

    execute "UPDATE projects SET lowest_trust_score = integrity_trust_score WHERE integrity_trust_score IS NOT NULL"
  end

  def down
    remove_column :projects, :lowest_trust_score
    remove_column :shop_orders, :card_grant_cents
    remove_column :shop_items, :pre_authorization_required
    remove_column :shop_items, :merchant_ids
    remove_column :shop_items, :card_grant_cents
  end
end
