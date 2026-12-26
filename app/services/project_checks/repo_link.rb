# frozen_string_literal: true

require "cgi"

module ProjectChecks
  # Compares links to a repository that are written differently: no scheme, www, letter case, a trailing slash,
  # .git, percent-encoding, a page inside the repository, or GitHub's API, raw file and Pages hosts.
  module RepoLink
    PATH_HOSTS = %w[github.com raw.githubusercontent.com codeload.github.com].freeze
    PAGES_HOST = /\A([a-z0-9-]+)\.github\.io\z/

    module_function

    def absolute(url)
      text = url.to_s.strip
      text.match?(%r{\A[a-z][a-z0-9+.-]*://}i) ? text : "https://#{text}"
    end

    # The Github::Client::Repo, or nil when the link isn't to a GitHub repository.
    def github_repo(url)
      uri = URI.parse(absolute(url))
      return unless uri.is_a?(URI::HTTP)

      host = uri.host.to_s.downcase.delete_prefix("www.")
      path = CGI.unescapeURIComponent(uri.path.to_s)
      if host == "api.github.com"
        path = path[%r{\A/repos(/.+)}, 1]
      elsif (owner = host[PAGES_HOST, 1])
        path = "/#{owner}/#{path.split('/').compact_blank.first || host}"
      elsif PATH_HOSTS.exclude?(host)
        return
      end
      path && Github::Client.parse_repo_url("https://github.com#{path}")
    rescue URI::InvalidURIError, ArgumentError
      nil
    end

    # The same for every link to one GitHub repository; for other hosts, the link without its scheme.
    def key(url)
      repo = github_repo(url)
      repo ? "github.com/#{repo.full_name}".downcase : without_scheme(url)
    end

    def without_scheme(url)
      absolute(url).downcase.sub(%r{\Ahttps?://(www\.)?}, "").sub(%r{/*(\.git)?/*\z}, "")
    end
  end
end
