# frozen_string_literal: true

class Outcome
  OCCASIONS = {
    "submitted" => {
      kinds: %w[shipped reshipped], tier: 2, glyph: "⚑", tone: :gold,
      headline: "Shipped."
    },
    "approved" => {
      kinds: %w[approved], tier: 3, glyph: "✔", tone: :green,
      headline: "Approved."
    },
    "rejected" => {
      kinds: [], tier: 0, glyph: "↺", tone: :red,
      headline: "Rejected."
    }
  }.freeze

  MARKERS = {
    "submitted" => %w[shipped reshipped],
    "approved" => %w[approved],
    "rejected" => %w[rejected reverted]
  }.freeze

  def self.for(project)
    occasion = OCCASIONS[project.status]
    return nil if occasion.nil?

    marker = project.events.shared.where(kind: MARKERS.fetch(project.status)).last
    return nil if marker.nil?

    new(project, occasion, marker)
  end

  attr_reader :project, :marker

  def initialize(project, occasion, marker)
    @project = project
    @occasion = occasion
    @marker = marker
  end

  def tier = @occasion[:tier]
  def glyph = @occasion[:glyph]
  def tone = @occasion[:tone]
  def headline = @occasion[:headline]
  def line = @occasion[:line]

  def user = project.user

  def key = "outcome-#{project.id}-#{marker.id}"

  # A submitted project's marker is its ship, whose body is the owner's own note.
  def verdict_words = (marker.body.presence unless project.submitted?)

  # ship!/decide! write the trail entry then the payout in one transaction, so a reship correctly finds no payout of its own.
  def payout
    return @payout if defined?(@payout)

    found = LedgerEntry.where(user: user, source: project, kind: @occasion[:kinds]).last
    @payout = found && found.created_at >= marker.created_at ? found : nil
  end

  def coins = payout&.coins.to_i

  def paid? = coins.positive?

  def coins_total = @coins_total ||= user.coins

  def xp_total = @xp_total ||= user.xp

  def level = Keep.level_for(xp_total)

  def leveled_up? = paid? && Keep.level_for(xp_total - payout.xp) != level

  def badges = @badges ||= user.badges.where(created_at: marker.created_at..).to_a

  def reveal? = leveled_up? || badges.any?

  def rung = @rung ||= Keep.rung_for(xp_total)

  def summary(line: self.line)
    parts = [ [ headline, line ].compact.join(" ") ]
    parts << "This earned #{coins} coins." if paid?
    parts << "You're level #{level}!" if leveled_up?
    parts << "New badge: #{badges.map(&:name).to_sentence}." if badges.any?
    parts.join(" ")
  end
end
