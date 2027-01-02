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

  def seconds_between(from, to)
    @pairs.sum { |first, last| [ [ last, to.to_f ].min - [ first, from.to_f ].max, 0 ].max }.round
  end
end
