# frozen_string_literal: true

require "csv"

namespace :card_grants do
  desc "Print a CSV of the dollar amount in each item's name or description. Changes nothing."
  task amounts: :environment do
    dollars = /(?<![A-Za-z])(?:US)?\$\s?(\d[\d,]*(?:\.\d{1,2})?)(?![\d.]*\s?(?:AUD|CAD|NZD|SGD|HKD))/

    puts CSV.generate_line(%w[item_id name amount merchant_ids pre_authorization_required status amounts_found])
    ShopItem.live.order(:id).each do |item|
      in_name, in_description = [ item.name, item.description ].map do |text|
        text.to_s.scan(dollars).flatten.map { format("%.2f", BigDecimal(it.delete(","))) }.uniq
      end
      found = in_name.presence || in_description
      next if found.empty? && !item.grant? && !item.kind_grant? && !item.name.match?(/grant|gift ?card/i)

      status = { 0 => "missing", 1 => "found" }.fetch(found.size, "ambiguous")
      status = "ambiguous" if in_name.one? && (in_description - in_name).any?
      puts CSV.generate_line([ item.id, item.name, item.card_grant_amount || (found.first if status == "found"),
                               item.merchant_ids.join(" "), item.pre_authorization_required?,
                               item.card_grant? ? "saved" : status,
                               (in_name | in_description).join(" ") ])
    end
  end

  desc "Save the amounts, merchant IDs and pre-authorization from a checked CSV: card_grants:save[/path/to.csv]"
  task :save, [ :path ] => :environment do |_task, args|
    abort "Pass the CSV: bin/rails \"card_grants:save[/path/to.csv]\"" unless args[:path].present? && File.file?(args[:path])

    pre_authorization = ->(row) { row["pre_authorization_required"].to_s.strip.casecmp?("true") }
    rows = CSV.read(args[:path], headers: true).select do |row|
      row["amount"].present? && (row["merchant_ids"].present? || pre_authorization.(row))
    end
    ShopItem.transaction do
      rows.each do |row|
        item = ShopItem.live.find(row.fetch("item_id"))
        abort "Item #{item.id} is now called \"#{item.name}\". Print the amounts again." if item.name != row["name"]

        item.pre_authorization_required = pre_authorization.(row) if row.key?("pre_authorization_required")
        item.update!(card_grant_amount: row["amount"], merchant_ids_text: row["merchant_ids"])
        item.record_version!(actor: nil, diff: item.tracked_changes)
        puts "#{item.name}: #{CardGrant.dollars(item.card_grant_cents)}, #{item.merchant_ids.size} merchant IDs, " \
             "pre-authorization #{item.pre_authorization_required? ? 'required' : 'not required'}"
      end
    end
    puts "Saved #{rows.size}."
  end
end
