# frozen_string_literal: true

ENV["BUNDLE_GEMFILE"] ||= File.expand_path("Gemfile", __dir__)
require "bundler/setup"
require_relative "voyage"

client = Voyage::Client.new(url: ENV.fetch("VOYAGE_URL", "http://localhost:3000"), key: ENV["VOYAGE_API_KEY"])
MCP::Server::Transports::StdioTransport.new(Voyage.server(client)).open
