# frozen_string_literal: true

class HelpTopicsController < ApplicationController
  skip_before_action :require_authentication!
  throttle_reads

  def show
    @topic = params[:topic]
    @help = HelpTopic::TOPICS.fetch(@topic) { raise ActiveRecord::RecordNotFound }
  end
end
