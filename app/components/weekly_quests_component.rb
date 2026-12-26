# frozen_string_literal: true

class WeeklyQuestsComponent < Ui::BaseComponent
  ID = "weekly_quests"

  def initialize(user:)
    @user = user
  end

  private

  def tasks = @tasks ||= Quests::Weekly.board(@user)

  def hours?(task) = task.key == "weekly_hours"

  # Whole hours would hide up to 59 minutes, which reads as missing time next to the circuit's total.
  def progress(task)
    return "#{task.counted} of #{task.target}" unless hours?(task)

    "#{helpers.hours_words(Quests::Weekly.tracked_seconds(@user))} of #{task.target}h"
  end

  def refresh_button
    at = Quests::HoursRefresh.next_at(@user)
    helpers.button_to(helpers.weekly_hours_refresh_path, form_class: "inline", disabled: at.present?,
                      class: "link tap-target whitespace-nowrap disabled:text-ink-500 disabled:no-underline",
                      data: { turbo_submits_with: "Refreshing…" }) do
      at ? safe_join([ "Refresh in ", countdown(at) ]) : "Refresh"
    end
  end

  def countdown(at)
    tag.time(helpers.countdown_text(at), datetime: at.iso8601,
             data: { controller: "countdown", countdown_at_value: at.iso8601, countdown_done_label_value: "Refresh" })
  end

  def reset_hint
    helpers.reset_hint(Quests::Weekly.resets_at(@user), zone: @user.time_zone_or_default,
                                                        id: "hint-weekly-reset", label: "Weekly reset")
  end
end
