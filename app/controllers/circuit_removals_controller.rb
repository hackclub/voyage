# frozen_string_literal: true

class CircuitRemovalsController < ApplicationController
  throttle to: 10, within: 1.minute, only: :create, by: -> { current_user.id }, with: -> { throttled_form }

  def create
    circuit = current_user.circuit
    user = circuit&.members&.find_by(id: params[:user_id])
    return refuse("You can't remove that member.") unless circuit&.remove!(user, by: current_user)

    redirect_to members_tab_path, notice: "Removed #{user.display_name} from #{circuit.name}."
  rescue Circuit::Refused => e
    refuse(e.message)
  end

  private

  def refuse(message) = redirect_to(members_tab_path, alert: message)

  def members_tab_path = overview_path(book: "circuit", show: "circuit-panel-members")
end
