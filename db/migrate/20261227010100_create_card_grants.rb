# frozen_string_literal: true

class CreateCardGrants < ActiveRecord::Migration[8.1]
  def change
    create_table :hcb_connections do |t|
      t.text :access_token, null: false
      t.text :refresh_token, null: false
      t.datetime :expires_at, null: false
      t.references :connected_by, null: false, foreign_key: { to_table: :users }
      t.timestamps
    end

    create_table :card_grants do |t|
      t.references :user, null: false, foreign_key: true
      t.references :shop_item, null: false, foreign_key: true
      t.string :hcb_id, index: { unique: true }
      t.string :email, null: false
      t.datetime :closed_at
      t.timestamps
      t.index %i[user_id shop_item_id], unique: true, where: "closed_at IS NULL", name: "index_card_grants_open"
    end

    create_table :card_grant_payouts do |t|
      t.references :shop_order, null: false, foreign_key: true, index: { unique: true }
      t.references :card_grant, foreign_key: true
      t.bigint :amount_cents, null: false
      t.integer :status, null: false, default: 0, index: true
      t.text :error
      t.string :claim_token
      t.datetime :claimed_at
      t.datetime :requested_at
      t.bigint :amount_before_cents
      t.datetime :sent_at
      t.timestamps
      # sending (1) and unclear (4): one unconfirmed payment per grant, so its HCB amount can be compared.
      t.index :card_grant_id, unique: true, where: "status IN (1, 4)", name: "index_card_grant_payouts_unconfirmed"
    end
  end
end
