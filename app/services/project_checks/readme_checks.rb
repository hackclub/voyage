# frozen_string_literal: true

module ProjectChecks
  class ReadmeChecks < Check
    check :readme_present, :hard
    check :readme_length, :soft
    check :readme_setup, :soft
    check :readme_visual, :hard
    check :readme_links, :soft
    check :readme_ai_generated, :soft
    check :readme_folder_tree, :soft
    check :readme_ai_disclosure, :soft

    MIN_WORDS = 150
    MAX_LINKS = 20
    LINK_THREADS = 5

    SETUP_HEADING = /^\s*(\#{1,6}\s*|\*\*)[^\n]*\b(install|set\s?up|getting\s+started|usage|how\s+to|build|quick\s?start|run|assembl|play|download|deploy)/i
    SETUP_COMMAND = /^\s*(\$\s*)?(git clone|npm (i|install|run)|pnpm|yarn|pip3? install|cargo (run|install|build)|go (run|install|build)|make\b|docker (run|compose)|python3? \S+\.py|bundle|flutter run)/i
    # GitHub stores an uploaded video as a bare user-attachments URL with no file extension.
    VISUAL = %r{!\[[^\]]*\](\([^)]+\)|\[[^\]]*\])|<img\b|<video\b|\.(gif|mp4|webm|mov)\b|youtube\.com|youtu\.be|vimeo\.com|github\.com/user-attachments/assets/}i
    IMAGE = /!\[[^\]]*\]\([^)]+\)|<img\b[^>]*>/i
    BADGE_URL = %r{shields\.io|badgen\.net|badge\.fury\.io|hackatime-badge|badge\.svg|skillicons\.dev|komarev\.com|vercel\.com/button}i
    MARKDOWN_LINK = /\[[^\]]*\]\(\s*<?([^)\s>]+)/
    HTML_LINK = /(?:href|src)\s*=\s*["']([^"']+)["']/i
    BARE_URL = %r{(?<![(<"'=])\bhttps?://[^\s)<>\]"'`]+}i
    SKIPPED_SCHEMES = /\A(#|mailto:|tel:|data:|javascript:)/i
    PLACEHOLDER_HOSTS = %w[example.com example.org example.net localhost].freeze

    EMOJI = /\A\p{Extended_Pictographic}/
    AI_PHRASES = [
      /(made|built) with (❤️|❤|♥|love)/i,
      /\b(seamless(ly)?|leverag(e|es|ing)|cutting-edge|empower(s|ing)?|streamline[sd]?)\b/i
    ].freeze
    AI_SIGNALS_NEEDED = 2
    FOLDER_TREE = /[├└]──/
    AI_TOOL = /\b(ai|a\.i\.|llms?|chatgpt|copilot|claude|gemini|gpt)\b/i
    AI_DISCLOSURE = /#{AI_TOOL}[^\n]{0,80}?\b(use[ds]?|usage|using|assist\w*|help\w*|generat\w*|wr[io]te|written|autocomplet\w*)\b|
                     \b(use[ds]?|usage|using|with(out)?|no|didn.?t|did\s+not|never)\b[^\n]{0,40}?#{AI_TOOL}/ix

    def readme_present
      return pass(:readme_present) if ctx.readme.present?

      failure(:readme_present, "There's no README in the repository. Add a README.md that says what the " \
                               "project is, how to use it, and shows a screenshot.")
    end

    def readme_length
      words = prose(ctx.readme!).scan(/[[:alpha:]][[:alnum:]'’-]*/).size
      if words < MIN_WORDS
        return failure(:readme_length, "Your README is short (#{words} words). Say what the project does, why " \
                                       "you made it and how to use it; aim for at least #{MIN_WORDS} words.",
                       evidence: [ "#{words} words" ])
      end

      pass(:readme_length, "#{words} words.")
    end

    def readme_setup
      return if project.software? && project.platforms == [ "web" ]
      return pass(:readme_setup) if ctx.readme!.match?(SETUP_HEADING) || ctx.readme!.match?(SETUP_COMMAND)

      failure(:readme_setup, "The README has no section on how to install, run or build the project. Add " \
                             "one so a reviewer can try it in a couple of minutes.")
    end

    def readme_visual
      return pass(:readme_visual) if without_badges(ctx.readme!).match?(VISUAL)

      if project.hardware?
        return failure(:readme_visual, "The README has no picture of the hardware. Add a render or a photo " \
                                       "of the build.")
      end

      failure(:readme_visual, "Add a screenshot, GIF or video of your project to your README. Badges don't count.")
    end

    def readme_links
      absolute, relative = links(ctx.readme!).partition { |link| link.match?(%r{\Ahttps?://}i) }
      dead = dead_relative(relative) + dead_absolute(absolute.first(MAX_LINKS))
      if dead.any?
        return failure(:readme_links, "#{dead.size} #{'link'.pluralize(dead.size)} in the README " \
                                      "#{dead.size == 1 ? "doesn't" : "don't"} work.", evidence: dead)
      end

      pass(:readme_links, "#{absolute.size + relative.size} links checked.")
    end

    def readme_ai_generated
      signals = ai_signals(ctx.readme!)
      return pass(:readme_ai_generated) if signals.size < AI_SIGNALS_NEEDED

      failure(:readme_ai_generated, "The README reads like it was written by AI. Reviewers reject AI-written " \
                                    "READMEs, so rewrite it in your own words.", evidence: signals)
    end

    def readme_folder_tree
      return pass(:readme_folder_tree) unless ctx.readme!.match?(FOLDER_TREE)

      failure(:readme_folder_tree, "The README has a folder tree drawn with ├── and └── lines. These often show " \
                                   "up in AI-written READMEs, which reviewers reject, so remove the tree unless " \
                                   "you wrote it yourself and it helps.")
    end

    def readme_ai_disclosure
      return pass(:readme_ai_disclosure) if ctx.readme!.match?(AI_DISCLOSURE)

      failure(:readme_ai_disclosure, "The README doesn't say whether you used AI. Add a line on what AI helped " \
                                     "with, or say you didn't use any.")
    end

    private

    def without_badges(text) = text.gsub(IMAGE) { |image| image.match?(BADGE_URL) ? "" : image }

    def ai_signals(text)
      outside_code = text.gsub(/```.*?```/m, "")
      headings = outside_code.scan(/^\#{1,6}[ \t]*(\S+)/).flatten.count { |word| word.match?(EMOJI) }
      bullets = outside_code.scan(/^[ \t]*[-*+][ \t]+(\S+)/).flatten.count { |word| word.match?(EMOJI) }
      signals = []
      signals << "#{headings} headings start with an emoji" if headings >= 3
      signals << "#{bullets} list items start with an emoji" if bullets >= 3
      signals + AI_PHRASES.filter_map { |phrase| text[phrase]&.then { |match| "\"#{match}\"" } }
    end

    def prose(text)
      text.gsub(/```.*?```/m, " ").gsub(/`[^`]*`/, " ").gsub(%r{https?://\S+}, " ").gsub(/<[^>]+>/, " ")
    end

    def links(text)
      found = text.scan(MARKDOWN_LINK).flatten + text.scan(HTML_LINK).flatten + text.scan(BARE_URL)
      found.map { |link| link.strip.sub(/[.,;:!?]+\z/, "") }.reject { |link| link.match?(SKIPPED_SCHEMES) }.uniq
    end

    def dead_relative(links)
      return [] if ctx.tree.truncated

      links.filter_map do |link|
        path = CGI.unescape(link.split(/[?#]/).first.to_s).delete_prefix("./").delete_prefix("/").delete_suffix("/")
        next if path.blank? || path.include?("..")
        next if paths.include?(path) || paths.any? { |p| p.start_with?("#{path}/") }

        link
      end
    end

    def dead_absolute(links)
      links = links.reject { |link| host_matches?(host_of(link), PLACEHOLDER_HOSTS) }
      threads = links.each_slice((links.size / LINK_THREADS.to_f).ceil.clamp(1, MAX_LINKS)).map do |slice|
        Thread.new { Rails.application.executor.wrap { slice.select { |link| dead?(link) } } }
      end
      ActiveSupport::Dependencies.interlock.permit_concurrent_loads { threads.flat_map(&:value) }
    end

    # Only a definite answer counts: sites that refuse bots, time out or sit on private addresses are left alone.
    def dead?(link)
      SafeHttp.get(link, max_bytes: 16.kilobytes).status.in?([ 404, 410 ])
    rescue SafeHttp::Unresolvable
      true
    rescue SafeHttp::Error
      false
    end
  end
end
