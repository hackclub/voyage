# frozen_string_literal: true

require "csv"

# Mailing rows for the orders on the fulfilment page. Shipping addresses are stored as free text, one line each,
# so they are split by position.
class ShopOrderMailingExport
  COLUMNS = [
    "First name", "Last name", "Address line 1", "Address line 2", "City", "State/Province",
    "Zip/Postal code", "Country", "Email", "Phone"
  ].freeze

  FORMULA_START = ShopOrderExport::FORMULA_START

  def initialize(orders)
    @orders = orders
  end

  def filename = "mailing-#{Date.current.iso8601}.csv"

  def to_csv
    CSV.generate do |csv|
      csv << COLUMNS
      @orders.reorder(:id).find_each { |order| csv << row(order) }
    end
  end

  private

  def row(order)
    first_name, last_name = order.shipping_name.to_s.strip.split(/\s+/, 2)
    line_1, line_2, city, state, postal, country = address_parts(order.shipping_address)
    [ first_name, last_name, line_1, line_2, city, state, postal, country, order.user.email, order.user.phone ]
      .map { |value| safe(value.presence) }
  end

  # The locality is the last line with a comma. Hack Club Auth leaves blank parts out (User#address_lines),
  # so with no comma, the line before a known country is taken as the city.
  def address_parts(address)
    line_1, *rest = address.to_s.split("\n").map(&:strip).compact_blank
    country = rest.pop if rest.any? && ShopItemRegion.covers_country?(rest.last)
    index = rest.rindex { |line| line.include?(",") } || (rest.size - 1 if country && rest.any?)
    return [ line_1, rest.join(", ").presence, nil, nil, nil, country ] if index.nil?

    [ line_1, rest[0...index].join(", ").presence, *locality_parts(rest[index]),
      [ *rest[(index + 1)..], country ].compact.join(", ").presence ]
  end

  # "City, State, Postal", "City, Postal" or "City, State": a second part with a digit in it is a postal code.
  def locality_parts(line)
    city, *rest = line.split(",").map(&:strip).compact_blank
    case rest.size
    when 0 then [ city, nil, nil ]
    when 1 then rest.first.match?(/\d/) ? [ city, nil, rest.first ] : [ city, rest.first, nil ]
    else [ city, rest.first, rest.drop(1).join(", ") ]
    end
  end

  def safe(value)
    return value unless value.is_a?(String) && value.match?(FORMULA_START)

    "'#{value}"
  end
end
