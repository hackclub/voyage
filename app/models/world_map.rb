# frozen_string_literal: true

module WorldMap
  STATES_PATH = Rails.root.join("app/assets/data/map_states.json")
  STATES = JSON.parse(File.read(STATES_PATH)).freeze
  # Per region: the ground the voyager can walk on, and the obstacles that block it and draw over it.
  TERRAIN = JSON.parse(File.read(Rails.root.join("app/assets/data/map_terrain.json"))).freeze

  FACINGS = %w[east southeast south southwest west northwest north northeast].freeze
  # Art exists for the west-facing side and three-quarter views; east-facing ones are mirrored.
  SPRITE_ART = {
    "south" => [ "south", false ], "north" => [ "north", false ],
    "west" => [ "west", false ], "east" => [ "west", true ],
    "southwest" => [ "southwest", false ], "southeast" => [ "southwest", true ],
    "northwest" => [ "northwest", false ], "northeast" => [ "northwest", true ]
  }.freeze

  WIDTH = 1600.0
  HEIGHT = 1200.0
  ASPECT = WIDTH / HEIGHT
  VIEW_BOX = "0 0 #{WIDTH.to_i} #{HEIGHT.to_i}"
  # Water past each map edge, matching SHORE_PAD in water_controller.js and the islets.svg view box.
  PAD = 240

  # Files in public/ keep their URL when replaced; the digest param makes browsers refetch.
  # Digests are recomputed while code reloading is on, so art replaced in development shows up without a restart.
  def self.versioned(path)
    return digest_url(path) if Rails.application.config.enable_reloading

    @versioned ||= {}
    @versioned[path] ||= digest_url(path)
  end

  def self.digest_url(path)
    "#{path}?v=#{Digest::MD5.file(Rails.public_path.join(path.delete_prefix("/"))).hexdigest[0, 8]}"
  end
  private_class_method :digest_url

  # Map pages that open an islet instead of a region in map_states.json.
  ISLETS = %w[fishing tbh arcade].freeze
  # Islets only members with the fairgrounds flag can open.
  FAIRGROUNDS_ISLETS = %w[arcade].freeze

  # Each islet SVG's viewBox, in map units. Matching it keeps the image only as big as its art, so
  # the hover outline filter runs over that area rather than the whole map.
  ISLET_ART = {
    "fishing" => { x: 164, y: 924, width: 244, height: 157 },
    "tbh" => { x: -143, y: 162, width: 289, height: 145 },
    "arcade" => { x: 1432, y: 336, width: 196, height: 136 }
  }.freeze

  # The jetty islet in public/map3/fishing-islet.svg, framed with room on its left for the reel.
  FISHING_FRAME = "-180 768 640 480"
  FISHING_BOUNDS = "140 927 374 1090"

  # The islet in public/map3/tbh-islet.svg, framed tightly so the creature on it is a big click
  # target, with room on the left for the panel.
  TBH_FRAME = "-231 60 400 300"
  TBH_BOUNDS = "-126 188 114 279"
  TBH_ART = { x: -21, y: 176, width: 71, height: 72 }.freeze

  # The islet in public/map3/arcade-islet.svg is in the bay east of Merino Fields, below the menu
  # bar, which covers the top of the map. The frame leaves the panel its left half. Below 64rem the panel stacks under the map, so the
  # narrow frame holds only the islet.
  ARCADE_FRAME = "605 -85 1000 750"
  ARCADE_NARROW = "1330 260 400 300"
  ARCADE_BOUNDS = "1455 370 1605 450"

  # Open water where message boats float. Each place is a boat's centre, in map units, clear of the
  # regions, the islets, the rainbow pot, the menu bar over the top of the map, and the Cecil prompt
  # and the journal in its bottom corners.
  BOAT_AREAS = {
    "south" => { name: "South water", places: [ [ 560, 1040 ], [ 680, 1100 ], [ 800, 1040 ], [ 920, 1100 ], [ 1040, 1050 ] ] },
    "southwest" => { name: "Southwest water", places: [ [ 60, 830 ],[ -120, 720 ], [ -40, 790 ], [ 320, 1160 ], [ 460, 1030 ] ] },
    "southeast" => { name: "Southeast water", places: [ [ 1140, 1090 ], [ 1240, 1130 ], [ 1150, 1150 ] ] }
  }.freeze

  def self.region_id(sigil) = STATES.find { |state| state["sigil"] == sigil }&.fetch("id")

  # Campaigns are published and suggested in this order.
  UNLOCK_ORDER = %w[quicksand-island ferris-city pyrospokes merino-fields mount-blair hotspot]
                 .map { |sigil| region_id(sigil) }.freeze

  def self.unlock_rank(region_id) = UNLOCK_ORDER.index(region_id) || UNLOCK_ORDER.size

  def self.image_hrefs(arcade:)
    paths = %w[/map3/islets.svg /map3/tbh-islet.svg /map3/tbh.webp /map3/fishing-islet.svg /map3/shore.png]
    paths.push("/map3/arcade-islet.svg") if arcade
    paths.map { |path| versioned(path) } + layers.map { |art, _| art["href"] }
  end

  # The art pieces overlap, so they are drawn back to front; a region later in the list also wins clicks on the overlap.
  def self.layers
    STATES.map { |state| [ state["art"].merge("href" => versioned(state["art"]["href"])), state ] }
          .sort_by { |art, _| art["layer"] }
  end

  def self.center(region)
    center_of(region["polygons"].max_by(&:length))
  end

  def self.terrain(region)
    TERRAIN.fetch(region["id"].to_s)
  end

  def self.start_point(region)
    center_of(terrain(region)["walkable"])
  end

  def self.facing(from, to)
    angle = Math.atan2(to[1] - from[1], to[0] - from[0])
    FACINGS[(angle / (Math::PI / 4)).round % 8]
  end

  def self.center_of(polygon)
    min_x, max_x = polygon.map(&:first).minmax
    min_y, max_y = polygon.map(&:last).minmax
    x = (min_x + max_x) / 2.0
    [ x, pull_inside(polygon, x, (min_y + max_y) / 2.0) ]
  end
  private_class_method :center_of

  TrailLayout = Data.define(:points, :edges)

  # Steps are spaced evenly along the region's trail route: the "trail" line in map_terrain.json when
  # the region has one, otherwise a route worked out from its walkable ground. Each path of the fork
  # runs beside the route, offset to one side, and the paths rejoin for the steps after the fork.
  # Points are keyed by step id, and :finish; edges are pairs of those keys.
  def self.trail_layout(region, campaign)
    before = campaign.steps_before_fork
    after = campaign.steps_after_fork
    columns = campaign.paths.map { |path| campaign.steps_on(path) }.reject(&:empty?)
    fork_slots = columns.map(&:size).max.to_i
    count = before.size + fork_slots + after.size + 1

    route = terrain(region)["trail"] || TrailRoute.for(region)
    lengths = route.each_cons(2).map { |(x1, y1), (x2, y2)| Math.hypot(x2 - x1, y2 - y1) }
    total = lengths.sum
    min_y, max_y = region["polygons"].max_by(&:length).map(&:last).minmax
    lane_gap = [ (max_y - min_y) * [ 0.2, 0.3 / [ columns.size - 1, 1 ].max ].min, 70.0 ].min
    step_length = total / [ count - 1, 1 ].max
    place = lambda do |slot, lane = 0.0|
      distance = count == 1 ? total / 2 : step_length * slot
      x, y = point_along(route, lengths, distance)
      next [ x.round(2), y.round(2) ] if lane.zero?

      # The lane is offset at a right angle to the route's direction over the neighbouring half steps.
      (x1, y1), (x2, y2) = [ -0.5, 0.5 ].map { |side| point_along(route, lengths, distance + step_length * side) }
      span = Math.hypot(x2 - x1, y2 - y1)
      [ (x - (y2 - y1) / span * lane * lane_gap).round(2), (y + (x2 - x1) / span * lane * lane_gap).round(2) ]
    end

    points = {}
    before.each_with_index { |step, slot| points[step.id] = place.(slot) }
    columns.each_with_index do |column, index|
      lane = index - (columns.size - 1) / 2.0
      column.each_with_index { |step, row| points[step.id] = place.(before.size + row, lane) }
    end
    after.each_with_index { |step, row| points[step.id] = place.(before.size + fork_slots + row) }
    points[:finish] = place.(count - 1)

    join = after.first&.id || :finish
    edges = before.each_cons(2).to_a + after.each_cons(2).to_a
    edges = edges.map { |pair| pair.map(&:id) }
    columns.each do |column|
      edges << [ before.last.id, column.first.id ] if before.any?
      edges.concat(column.each_cons(2).map { |pair| pair.map(&:id) })
      edges << [ column.last.id, join ]
    end
    edges << [ (after.last || before.last).id, :finish ] if columns.empty? ? before.any? : after.any?
    TrailLayout.new(points: points, edges: edges)
  end

  def self.point_along(route, lengths, distance)
    distance = distance.clamp(0.0, lengths.sum)
    lengths.each_with_index do |length, index|
      if distance <= length || index == lengths.size - 1
        (x1, y1), (x2, y2) = route[index], route[index + 1]
        t = length.zero? ? 0.0 : distance / length
        return [ x1 + (x2 - x1) * t, y1 + (y2 - y1) * t ]
      end
      distance -= length
    end
  end
  private_class_method :point_along

  def self.pull_inside(polygon, x, y)
    spans = scanline_spans(polygon, x)
    return y if spans.empty?

    top, bottom = spans.min_by { |a, b| y.between?(a, b) ? 0 : [ (a - y).abs, (b - y).abs ].min }
    margin = [ (bottom - top) * 0.2, 8.0 ].min
    return (top + bottom) / 2.0 if bottom - top < margin * 2

    y.clamp(top + margin, bottom - margin)
  end
  private_class_method :pull_inside

  def self.scanline_spans(polygon, x)
    crossings = polygon.each_index.filter_map do |i|
      (x1, y1), (x2, y2) = polygon[i], polygon[(i + 1) % polygon.length]
      next unless (x1 <= x && x < x2) || (x2 <= x && x < x1)

      y1 + (y2 - y1) * (x - x1) / (x2 - x1)
    end
    crossings.sort.each_slice(2).select { |pair| pair.length == 2 }
  end
end
