# frozen_string_literal: true

# Never shows PII from Hack Club Auth (email, real name, location): these are minors.
class ProfilesController < ApplicationController
  include PublicProfiles

  PROJECT_PREVIEW = 2

  throttle to: 120, within: 1.minute, with: -> { head :too_many_requests }

  def show
    user = own_profile || public_profile
    return unless user

    render_profile(user)
  end

  private

  def redirect_to_current_name(user)
    redirect_to profile_path(user.username), status: :moved_permanently
  end

  def render_profile(user)
    profile_sidebar(user)
    @approved_count = user.projects.kept.real.approved.count
    @project_count = user.projects.kept.real.count
    @projects = profile_projects(user).limit(PROJECT_PREVIEW).to_a
    @activity = ProfileActivity.for(user)
    @circuit = user.circuit
    @circuit_members = @circuit&.members&.publicly_visible&.includes(avatar_attachment: :blob)
    @stickers = user.guestbook_stickers.on_page.to_a
    @comments = paginate(user.profile_comments.by_authors_in_good_standing.newest_first
                             .includes(author: { avatar_attachment: :blob }), per: 30, param: :notes_page)
    @mentioned = Mention.where(mentioner: @comments.to_a).includes(:mentionable)
                        .group_by(&:mentioner_id).transform_values { |rows| rows.map(&:mentionable).compact }
    @reactions = Reactions.for(@comments.to_a, viewer: current_user)
  end
end
