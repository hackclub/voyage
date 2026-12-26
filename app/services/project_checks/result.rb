# frozen_string_literal: true

module ProjectChecks
  # `hard` blocks shipping, `soft` needs the owner to acknowledge it, `suggestion` is shown to the owner
  # without needing a tick, `info` is shown to reviewers only.
  # `error` means the check could not run; it never blocks.
  Result = Data.define(:key, :severity, :status, :message, :evidence) do
    def self.pass(key, severity, message = nil, evidence: []) = build(key, severity, "pass", message, evidence)
    def self.failure(key, severity, message, evidence: []) = build(key, severity, "fail", message, evidence)
    def self.skipped(key, severity, message) = build(key, severity, "skipped", message, [])
    def self.error(key, severity, message) = build(key, severity, "error", message, [])

    def self.build(key, severity, status, message, evidence)
      new(key: key.to_s, severity: severity.to_s, status: status, message: message.to_s,
          evidence: Array(evidence).map(&:to_s).first(20))
    end

    def self.from_h(hash)
      hash = hash.to_h.stringify_keys
      new(key: hash["key"].to_s, severity: hash["severity"].to_s, status: hash["status"].to_s,
          message: hash["message"].to_s, evidence: Array(hash["evidence"]))
    end

    def failed? = status == "fail"
    def passed? = status == "pass"
    def errored? = status == "error"
    def hard? = severity == "hard"
    def soft? = severity == "soft"
    def info? = severity == "info"
    def suggestion? = severity == "suggestion"
    def label = LABELS.fetch(key, key.humanize)
    def acknowledge_label = NOT_APPLICABLE_KEYS.include?(key) ? "doesn't apply to my project" : "tick to ship anyway"
    def field
      return :demo_url if key.start_with?("demo_")

      :repo_url if key == "repo_public"
    end
    def readme? = key.start_with?("readme_")
  end

  NOT_APPLICABLE_KEYS = %w[hardware_pcb hardware_firmware release_present].freeze

  LABELS = {
    "repo_public" => "Public repository",
    "source_present" => "Source code in the repository",
    "readme_present" => "README",
    "demo_reachable" => "Demo link loads",
    "demo_not_repo" => "Demo link isn't the repository",
    "demo_host_allowed" => "Demo host is accepted",
    "demo_video_public" => "Demo video is public",
    "readme_length" => "README length",
    "readme_setup" => "README has setup or usage steps",
    "readme_visual" => "README has a screenshot or video",
    "readme_links" => "Links in the README work",
    "readme_ai_generated" => "README written by you",
    "readme_folder_tree" => "README has no folder tree",
    "readme_ai_disclosure" => "README says whether AI was used",
    "demo_login_required" => "Test account for the demo",
    "demo_store_listing" => "Store listing for this project type",
    "release_present" => "Downloadable build or store listing",
    "hardware_bom" => "Bill of materials",
    "hardware_pcb" => "Schematic and PCB files",
    "hardware_cad" => "3D models in an editable format",
    "hardware_firmware" => "Firmware",
    "project_files" => "Project files",
    "relative_paths" => "File references",
    "absolute_paths" => "Paths to your own computer",
    "new_commits" => "New commits",
    "web_commits" => "Commits made in git",
    "commit_history" => "Commit history",
    "fork_of" => "Fork",
    "duplicate_repo" => "Same repository on another project",
    "shipped_elsewhere" => "Shipped to another program",
    "committed_binaries" => "Executables committed to the repository",
    "contributors" => "Other contributors"
  }.freeze
end
