# frozen_string_literal: true

module FraudHelper
  # Nil without a Hackatime id, since Telescreen addresses by it.
  def telescreen_url(project, from: nil, to: nil)
    id = project.user.hackatime_user_id.presence
    return nil if id.blank?

    # Telescreen splits `p` on commas, then turns `%2C` inside each name back into a comma.
    names = project.hackatime_links.map { |link| link.hackatime_project_name.gsub(",", "%2C") }
    query = { u: id, p: names.join(","), d: telescreen_range(from, to) }.compact_blank

    "#{Rails.application.config.fraud.telescreen_url}/workbench/hackatime/overview?#{query.to_query}"
  end

  # Telescreen resolves the event slug and redirects to the project page.
  def fraud_review_url(project)
    return nil if project.fraud_project_id.blank?

    fraud = Rails.application.config.fraud
    "#{fraud.telescreen_url}/robert/by-slug/#{ERB::Util.url_encode(fraud.event_slug)}" \
      "/projects/#{ERB::Util.url_encode(project.fraud_project_id)}"
  end

  def telescreen_range(from, to)
    return nil if from.blank? || to.blank?

    first, last = [ from.to_date, to.to_date ].minmax
    "#{first.iso8601}-#{last.iso8601}"
  end

  FRAUD_PILLS = {
    "unchecked" => [ "No report", :neutral ],
    "pending" => [ "Pending", :grape ],
    "passed" => [ "Passed", :green ],
    "failed" => [ "Failed", :red ],
    "deduction_pending" => [ "Deduction pending", :gold ]
  }.freeze

  def fraud_pill(project)
    label, tone = FRAUD_PILLS.fetch(project.integrity_status, [ "Fraud report", :neutral ])
    label = "#{label} (#{project.integrity_trust_score}/10)" if project.integrity_trust_score
    [ label, tone ]
  end

  def checks_pill(run)
    if run.nil? then [ "No checks", :neutral ]
    elsif run.in_progress? && !run.stalled? then [ "Checks running", :neutral ]
    elsif run.errored? || run.stalled? then [ "Checks didn't finish", :red ]
    elsif run.hard_failures.any? then [ "#{pluralize(run.hard_failures.size, 'check')} failed", :red ]
    elsif run.soft_failures.any? then [ pluralize(run.soft_failures.size, "warning"), :gold ]
    elsif run.reviewer_checks_running? then [ "Checks running", :neutral ]
    elsif run.reviewer_checks_unfinished? then [ "Checks didn't finish", :red ]
    else [ "Checks passed", :green ]
    end
  end
end
