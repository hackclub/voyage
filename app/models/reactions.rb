# frozen_string_literal: true

# Reaction counts for a page of devlogs or comments, in two queries however many records there are.
class Reactions
  Kind = Data.define(:key, :name, :url)

  KINDS = Like.kinds.keys.map do |key|
    emote = MapParty::EMOTES.find { it[:name] == key }
    Kind.new(key: key, name: key.delete_prefix("tw_").humanize, url: emote&.fetch(:url))
  end.index_by(&:key).freeze

  Summary = Data.define(:counts, :mine) do
    def total = counts.values.sum

    def top = KINDS.values.select { counts.key?(it.key) }.sort_by.with_index { |kind, i| [ -counts[kind.key], i ] }.first(3)
  end

  def self.for(records, viewer:) = new(records, viewer: viewer)

  def initialize(records, viewer:)
    @records = Array(records)
    @viewer = viewer
  end

  def [](record)
    key = [ record.class.name, record.id ]
    Summary.new(counts: counts.fetch(key, {}), mine: KINDS[mine[key]])
  end

  private

  def likes = Like.where(likeable: @records)

  def counts
    @counts ||= if @records.empty?
      {}
    else
      likes.group(:likeable_type, :likeable_id, :kind).count
           .each_with_object({}) { |((type, id, kind), count), all| (all[[ type, id ]] ||= {})[kind] = count }
    end
  end

  def mine
    @mine ||= if @viewer.blank? || @records.empty?
      {}
    else
      likes.where(liker: @viewer).pluck(:likeable_type, :likeable_id, :kind).to_h { |type, id, kind| [ [ type, id ], kind ] }
    end
  end
end
