# frozen_string_literal: true

class SessionsController < ApplicationController
  skip_before_action :require_authentication!, only: %i[passthru create failure]
  skip_before_action :verify_authenticity_token, only: %i[create failure]

  throttle to: 60, within: 1.minute, only: %i[create],
           with: -> { redirect_to root_path, alert: "Too many sign-in attempts. Try again in a minute." }

  def onboarding_exempt? = true

  def prelaunch_page? = true

  def hackatime_restriction_exempt? = true

  def impersonation_write_allowed? = action_name == "destroy"

  def passthru
    redirect_to root_path, alert: "#{params[:provider].to_s.titleize} sign-in isn't configured on this server."
  end

  def create
    auth = request.env["omniauth.auth"]
    return failure if auth.blank?
    # Checked before from_omniauth, which would create the account.
    if rsvp_stage? && !User.find_by(hca_id: auth.uid)&.admin?
      return redirect_to root_path, alert: "Voyage isn't open yet. Only staff can sign in right now."
    end

    # Must read before sign_in: it calls reset_session, wiping these.
    refreshing = request.env["omniauth.params"]&.key?("address_refresh")
    refreshing_name = request.env["omniauth.params"]&.key?("name_refresh")
    destination = local_path(refreshing || refreshing_name ? request.env["omniauth.origin"] : session[:return_to])
    applicant = session[Onboarding::Applicant::KEY]
    referrer_id = session[ReferralLinks::SESSION_KEY]
    utm = session[UtmTracking::SESSION_KEY]
    signed_in_as = current_user
    if refreshing_name && (!signed_in_as || signed_in_as.hca_id != auth.uid.to_s)
      return redirect_to(destination || overview_path, alert: "Use the same Hack Club Auth account to refresh your name.")
    end
    user = User.from_omniauth(auth)
    return redirect_to root_path, alert: SUSPENDED_ALERT if user.suspended?
    return redirect_to(destination || overview_path, name_result(user)) if refreshing_name
    return redirect_to(destination || overview_path, address_result(user)) if refreshing && signed_in_as == user

    if user.previously_new_record?
      record_referrer(user, referrer_id)
      record_utm(user, utm)
    end
    sign_in(user)
    Rsvp.claim!(user)
    session[Onboarding::Applicant::KEY] = applicant if applicant.present?
    lost_username = Onboarding::Applicant.apply(session, user)
    # After apply: the refresh fetches the Slack photo unless a custom avatar is already saved.
    SlackProfileRefreshJob.perform_later(user_id: user.id) if Slack::Directory.due_a_refresh?(user)

    flash[:alert] = "@#{lost_username} isn't available any more. Pick another username." if lost_username
    redirect_to(destination || after_sign_in_path(user), notice: welcome_notice(user))
  rescue ArgumentError, ActiveRecord::RecordInvalid => e
    Rails.logger.error("Hack Club Auth callback failed: #{e.class}: #{e.message}")
    redirect_to root_path, alert: "Sign-in failed. Try again."
  end

  def destroy
    current_user&.end_sessions! unless impersonating?
    reset_session
    redirect_to root_path, notice: "Signed out."
  end

  def failure
    reason = request.env["omniauth.error.type"].presence || params[:message]
    strategy = request.env["omniauth.error.strategy"]&.name || params[:strategy]
    Rails.logger.warn("OmniAuth failure: #{reason} (#{strategy}): #{request.env['omniauth.error']&.message}")

    if request.env["omniauth.params"]&.key?("name_refresh")
      return redirect_to local_path(request.env["omniauth.origin"]) || overview_path,
                         alert: "Your name wasn't refreshed. Try again."
    end

    if current_user && request.env["omniauth.params"]&.key?("back") && strategy.to_s.in?(%w[hackatime lapse])
      return redirect_to url_from(request.env["omniauth.origin"]) || overview_path,
                         alert: "#{strategy.to_s.capitalize} wasn't connected. Try again."
    end

    redirect_to root_path, alert: FAILURE_MESSAGES.fetch(reason.to_s, FAILURE_MESSAGES.default)
  end

  # Fixed copy keyed on OmniAuth's error type: the provider's raw error text is attacker-influenced.
  FAILURE_MESSAGES = Hash.new("Sign-in failed. Please try again.").merge(
    "access_denied" => "Sign-in was cancelled. You can try again anytime.",
    "csrf_detected" => "Your sign-in couldn't be matched to this browser session. " \
                       "Check that you're on #{Rails.application.config.app_url} " \
                       "and that cookies are enabled, then try again.",
    "invalid_scope" => "This app asked Hack Club Auth for access it isn't registered " \
                       "for. That's a bug on our side. Please report it.",
    "timeout" => "Hack Club Auth didn't answer in time. Please try again.",
    "failed_to_connect" => "We couldn't reach Hack Club Auth. Please try again shortly."
  ).freeze

  private

  def record_referrer(user, referrer_id)
    user.update_column(:referrer_id, referrer_id) if referrer_id && User.exists?(referrer_id)
  end

  # The origin and the stored path both come from the browser, so only a path on this site is followed.
  def local_path(value)
    value if value.is_a?(String) && value.match?(%r{\A/(?!/)[^\\[:space:][:cntrl:]]*\z})
  end

  def address_result(user)
    return { notice: "Shipping address updated." } if user.address_on_file?

    { alert: "Hack Club Auth still has no shipping address for you. Add one there, then try again." }
  end

  def name_result(user)
    if user.last_name_incomplete?
      { alert: "Your Auth profile still shows a short last name. Edit your profile, then refresh again." }
    else
      { notice: "Name refreshed." }
    end
  end

  def after_sign_in_path(user)
    user.onboarded? ? overview_path : onboarding_path(user.onboarding_step)
  end

  # Someone heading into onboarding gets the story instead of a toast.
  def welcome_notice(user)
    return nil unless user.onboarded?

    "Welcome back, #{user.display_name}."
  end
end
