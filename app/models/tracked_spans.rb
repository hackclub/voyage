# frozen_string_literal: true

# Stretches of Hackatime time as [start, end] pairs of epoch seconds. Time covered by several pairs counts once.
class TrackedSpans
  def initialize(pairs, within:)
    first, last = within.begin.to_f, within.end.to_f
    clipped = pairs.map { |from, to| [ from.to_f.clamp(first, last), to.to_f.clamp(first, last) ] }
    @pairs = clipped.select { |from, to| to > from }.sort.each_with_object([]) do |(from, to), merged|
      if merged.any? && from <= merged.last[1]
        merged.last[1] = [ merged.last[1], to ].max
      else
        merged << [ from, to ]
      end
    end
  end

  def empty? = @pairs.empty?

  # Seconds keyed by [date, hour / slot_hours] in the zone. Every UTC offset is a multiple of 15 minutes, so a step that
  # ends on one never crosses an hour or a clock change.
  def by_slot(zone, slot_hours:)
    @pairs.each_with_object(Hash.new(0)) do |(from, to), slots|
      while from < to
        stop = [ ((from / STEP).floor + 1) * STEP, to ].min
        local = Time.at(from).in_time_zone(zone)
        slots[[ local.to_date, local.hour / slot_hours ]] += stop - from
        from = stop
      end
    end
  end

  STEP = 15.minutes.to_i
  private_constant :STEP

  def seconds_between(from, to)
    @pairs.sum { |first, last| [ [ last, to.to_f ].min - [ first, from.to_f ].max, 0 ].max }.round
  end
end
