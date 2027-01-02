# frozen_string_literal: true

module IntrospectHelper
  def introspect_url(project, snapshot)
    repo = ProjectChecks::RepoLink.github_repo(project.repo_url)
    return unless repo

    query = {
      repo_url: "https://github.com/#{repo.full_name}",
      demo_url: (project.demo_url if Ui::ExternalLinkComponent.safe_url?(project.demo_url)),
      slack_id: project.user.slack_id.presence,
      hours: (snapshot.tracked_hours if snapshot&.fetched?),
      hackatime_projects: snapshot ? snapshot.link_names : project.hackatime_links.map(&:hackatime_project_name)
    }
    "https://introspect.sahil.ink/?#{URI.encode_www_form(query.compact)}"
  end
end
