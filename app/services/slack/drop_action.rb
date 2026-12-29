# frozen_string_literal: true

module Slack
  class DropAction
    attr_reader :kind, :category, :reaction, :text, :metadata

    def initialize(kind:, category: nil, reaction: nil, text: nil, reply_in_thread: false, metadata: {})
      @kind = kind.to_sym
      @category = category&.to_s
      @reaction = reaction
      @text = text
      @reply_in_thread = !!reply_in_thread
      @metadata = metadata
    end

    def self.none = new(kind: :none)

    def none? = kind == :none
    def reply_in_thread? = @reply_in_thread
  end
end
