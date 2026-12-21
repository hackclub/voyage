# frozen_string_literal: true

module CurrentCircuit
  extend ActiveSupport::Concern

  private

  def load_current_circuit
    @circuit = current_user.circuit
    @days_left = CircuitWeek.days_left_now
    @threshold_hours = settings.circuit_threshold_hours

    if @circuit
      @week = @circuit.current_week!
      Circuits::Tick.queue(@circuit)
      @members = @week ? @week.counted_members.to_a : []
      @nudged_ids = @week ? CircuitNudge.sent_today_by(current_user).pluck(:recipient_id) : []
      @inactive_ids = @week ? @circuit.inactive_member_ids : []
      @past_weeks = @circuit.weeks.ended.newest_first.includes(members: :user).limit(4)
      @sent_invitations = @circuit.invitations.live.newest_first.includes(:invitee, :inviter)
    else
      # Recently lapsed invites stay listed as expired, so the person knows to ask for a new one.
      @received_invitations = current_user.circuit_invitations.pending.where(expires_at: 7.days.ago..)
                                          .newest_first.includes(:circuit, :inviter)
    end
  end

  def circuit_page_path = overview_path(book: "circuit")
end
