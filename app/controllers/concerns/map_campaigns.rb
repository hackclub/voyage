# frozen_string_literal: true

module MapCampaigns
  extend ActiveSupport::Concern

  Panel = Data.define(:region, :campaign, :enrollment, :crowds, :layout, :frame, :narrow, :side, :bounds, :sprite)

  private

  # Every published campaign is rendered onto the one map page, so zooming from region to region
  # never waits on the server; the page only fetches again when a form changes something.
  def load_map_campaigns
    @regions = WorldMap::STATES
    published = Campaign.published.includes(
      { paths: { npc_portrait_attachment: AttachedMedia::DISPLAY_PRELOAD } },
      { npc_portrait_attachment: AttachedMedia::DISPLAY_PRELOAD },
      { steps: :path }, { reward_item: { image_attachment: AttachedMedia::DISPLAY_PRELOAD } }
    ).in_story_order
    campaigns = published.index_by(&:region_id)
    @unlocked_region_ids = campaigns.keys.to_set
    # The map plays each of these regions' unlock animation once, on the first visit after its campaign is published.
    @progress_unlocked_region_ids = signed_in? ? published.drop(1).map(&:region_id) : []
    crowds = CampaignCrowds.for(campaigns.values.map(&:id), except: current_user&.id)
    enrollments = {}
    if signed_in?
      @active_enrollment = current_user.campaign_enrollments.active.includes(:campaign).first
      enrollments = current_user.campaign_enrollments.where(campaign_id: campaigns.values.map(&:id)).index_by(&:campaign_id)
      if @active_enrollment.nil?
        @next_campaign_region_id = published.find { |campaign| enrollments.exclude?(campaign.id) }&.region_id
      end
      # The first region stays drawn as locked until the home tour ends, which plays its unlock animation.
      touring = current_user.tour_seen_at.nil? || params[:tour].present?
      first_region_id = published.first&.region_id
      first_is_next = first_region_id.present? && @next_campaign_region_id == first_region_id
      if touring
        @tour_unlock_region_id = first_region_id if first_is_next
      else
        if first_region_id && cookies[:first_unlock] == current_user.id.to_s
          # The walk ended on another page, so the first region's unlock plays here, once.
          @progress_unlocked_region_ids << first_region_id
          cookies.delete(:first_unlock)
        end
        @island_tour_region_id = first_region_id if first_is_next && @focus_region.nil? && current_user.can_earn?
      end
    end
    @map_panels = @regions.map do |region|
      campaign = campaigns[region["id"]]
      enrollment = campaign && enrollments[campaign.id]
      layout = campaign && WorldMap.trail_layout(region, campaign)
      side, frame = zoom_frame(region)
      Panel.new(region: region, campaign: campaign, enrollment: enrollment, crowds: crowds, layout: layout,
                frame: frame, narrow: narrow_frame(region), side: side,
                bounds: region_bounds(region).values_at(0, 2, 1, 3).join(" "),
                sprite: sprite_start(region, campaign, enrollment, layout))
    end
  end

  # The voyager stands on the step an enrollment is up to, facing the next one. At a fork it stands on
  # the last shared step, facing between the path heads. Before enrolling it stands on the first step;
  # on an island without a campaign, on open ground.
  def sprite_start(region, campaign, enrollment, layout)
    key, facing, point = nil
    if enrollment&.completed?
      key, facing = :finish, "south"
    elsif enrollment&.active? && enrollment.at_fork? &&
          (heads = campaign.paths.filter_map { |path| layout.points[campaign.steps_on(path).first&.id] }).any?
      ahead = heads.transpose.map { |values| values.sum / values.size }
      key = campaign.steps_before_fork.last&.id
      point = key ? layout.points[key] : ahead
      facing = WorldMap.facing(point, ahead) if key
    elsif campaign
      route = campaign.route_for(enrollment)
      done = enrollment ? enrollment.step_completions.pluck(:campaign_step_id).to_set : Set.new
      index = route.index { |step| !step.prize? && done.exclude?(step.id) }
      if index
        key = route[index].id
        facing = WorldMap.facing(layout.points[key], layout.points[route[index + 1]&.id || :finish])
      end
    end
    point ||= key ? layout.points[key] : WorldMap.start_point(region)
    { x: point[0].round(2), y: point[1].round(2), facing: facing || "south", key: key }
  end

  # The save is read, not written: passive income is paid when the page syncs, so a visit that never
  # opens the islet doesn't move the clock. The leaderboard is fetched by the page once the islet opens.
  def load_tbh_game
    @tbh_game = current_user.tbh_game || current_user.build_tbh_game
  end

  def load_map_weather
    @weather = MapWeather.find(params[:weather]) || MapWeather.current
    @rainbow_emptied = signed_in? && @weather.key == "rainbow" && Rainbow.current&.emptied_by?(current_user)
  end

  def region_bounds(region)
    points = region["polygons"].flatten(1)
    min_x, max_x = points.map(&:first).minmax
    min_y, max_y = points.map(&:last).minmax
    [ min_x, max_x, min_y, max_y ]
  end

  def zoom_frame(region)
    min_x, max_x, min_y, max_y = region_bounds(region)
    center_x = (min_x + max_x) / 2.0
    center_y = (min_y + max_y) / 2.0
    side = center_x < WorldMap::WIDTH / 2 ? :right : :left
    width = [ (max_x - min_x) / 0.66, (max_y - min_y) * 1.1 * WorldMap::ASPECT ].max
    width = [ width, WorldMap::WIDTH ].min
    height = width / WorldMap::ASPECT
    x = center_x - width * (side == :right ? 0.22 : 0.78)
    y = center_y - height / 2
    x = x.clamp(0, WorldMap::WIDTH - width)
    y = y.clamp(0, WorldMap::HEIGHT - height)
    [ side, [ x, y, width, height ].map { |n| n.round(2) }.join(" ") ]
  end

  def narrow_frame(region)
    min_x, max_x, min_y, max_y = region_bounds(region)
    side = [ [ max_x - min_x, max_y - min_y ].max / 0.8, WorldMap::HEIGHT ].min
    x = ((min_x + max_x) / 2.0 - side / 2).clamp(0, WorldMap::WIDTH - side)
    y = ((min_y + max_y) / 2.0 - side / 2).clamp(0, WorldMap::HEIGHT - side)
    [ x, y, side, side ].map { |n| n.round(2) }.join(" ")
  end
end
