# frozen_string_literal: true

module Api
  module V1
    module Review
      # Read only: unlike the web review page, nothing here claims, fetches, refreshes or checks.
      class ProjectsController < Api::V1::BaseController
        include Pagination

        # These name other members' projects or other programs' records, which is fraud review material.
        WITHHELD_CHECKS = %w[duplicate_repo shipped_elsewhere approved_elsewhere_since_start].freeze

        EMAIL = /[\w.+-]+@[\w-]+(\.[\w-]+)+/

        before_action :require_reviewer!

        def index
          queue = ReviewQueue.new(@key_owner, params.permit(:type, :platform, :ship, :sort, :group, platform: []))
          filtered = queue.filter(Project.not_draft.includes(:user, :hackatime_links)).without_default_tutorials
          page = paginate(queue.arrange(queue.others(filtered), after_group: queue.claimed_last))
          yours = page.page == 1 ? queue.arrange(queue.mine(filtered)).to_a : []
          reships = ProjectEvent.reshipped.where(project_id: (yours + page.to_a).map(&:id)).pluck(:project_id).to_set

          render json: { yours: yours.map { queue_item(it, reships) }, projects: page.map { queue_item(it, reships) },
                         page: page.page, pages: page.pages, total: page.total }
        end

        def show
          render json: { project: detail(Project.not_draft.find(params[:id])) }
        end

        private

        def require_reviewer!
          render_error :forbidden, "This account can't review." unless @key_owner.can_review?
        end

        # Never display_name, which falls back to the real name.
        def username(user) = user&.username.presence

        def summary(project)
          { id: project.id, title: project.title, project_type: project.project_type, platforms: project.platforms,
            repo_url: project.repo_url, demo_url: project.demo_url, author: username(project.user),
            shipped_at: project.shipped_at }
        end

        def queue_item(project, reships)
          summary(project).merge(hours: project.counted_hours, reship: reships.include?(project.id),
                                 claimed_by_other: project.claimed_by_other?(@key_owner).present?)
        end

        def detail(project)
          summary(project).merge(
            status: project.status,
            description: project.description,
            ship_note: project.events.where(kind: %i[shipped reshipped]).last&.body,
            hours: hours(project),
            devlogs: project.devlogs.map { devlog(it) },
            checks: checks(project),
            past_reviews: project.past_ships.map { past_review(it) }
          )
        end

        def hours(project)
          review = project.next_hour_review(reviewer: @key_owner)
          fetched = project.current_ship_snapshot&.fetched?
          { tracked: (review.tracked_hours if fetched), ai: (review.ai_hours if fetched),
            art: (review.art_hours if fetched), approved_so_far: project.approved_hours }
        end

        def devlog(devlog)
          { id: devlog.id, body: devlog.body, link: devlog.link, status: devlog.status,
            hours: devlog.covered_hours, review_note: devlog.review_note, created_at: devlog.created_at }
        end

        def checks(project)
          run = project.current_ship_snapshot&.check_run
          return if run.nil?

          results = run.result_list.reject { WITHHELD_CHECKS.include?(it.key) }
          { status: run.stalled? ? "stalled" : run.status, finished_at: run.finished_at, commit_sha: run.commit_sha,
            links_changed: !run.matches?(project), reviewer_checks_status: run.reviewer_status,
            override_reason: run.override_reason, overridden_by: username(run.overridden_by),
            results: results.map do |result|
              { key: result.key, label: result.label, severity: result.severity, status: result.status,
                message: redact(result.message), evidence: result.evidence.map { redact(it) },
                overridden: run.overridden?(result) }
            end }
        end

        def redact(text) = text && text.to_s.gsub(EMAIL, "[email]")

        def past_review(ship)
          review = ship.review
          { number: ship.number, shipped_at: ship.shipped_at, decided_at: ship.decided_at, verdict: ship.verdict,
            reviewer: username(ship.reviewer), message: ship.message, tracked_hours: review&.tracked_hours,
            approved_hours: review&.approved_hours, justification: review&.justification }
        end
      end
    end
  end
end
