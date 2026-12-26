# frozen_string_literal: true

class DevlogActivity
  COMMENTS_SHOWN = 3

  def self.for(devlogs, viewer:, all_comments: false) = new(devlogs, viewer: viewer, all_comments: all_comments)

  def initialize(devlogs, viewer:, all_comments: false)
    @devlogs = Array(devlogs)
    @viewer = viewer
    @all_comments = all_comments
  end

  def reactions(devlog) = devlog_reactions[devlog]

  def comment_reactions(comment) = reactions_on_comments[comment]

  def comments(devlog) = comments_by_devlog.fetch(devlog.id, [])

  def comment_count(devlog) = comment_counts.fetch(devlog.id, 0)

  def mentioned(record) = mentions_by_record.fetch([ record.class.name, record.id ], [])

  private

  attr_reader :devlogs, :viewer, :all_comments

  def ids = @ids ||= devlogs.map(&:id)

  def devlog_reactions = @devlog_reactions ||= Reactions.for(devlogs, viewer: viewer)

  def reactions_on_comments
    @reactions_on_comments ||= Reactions.for(comments_by_devlog.values.flatten, viewer: viewer)
  end

  def comment_counts
    @comment_counts ||= ids.empty? ? {} : DevlogComment.by_authors_in_good_standing.where(devlog_id: ids)
                                                       .group(:devlog_id).count
  end

  def comments_by_devlog
    @comments_by_devlog ||= if ids.empty?
      {}
    else
      by_id = devlogs.index_by(&:id)
      shown_comments.includes(author: { avatar_attachment: :blob }).order(:created_at, :id)
                    .each { |comment| comment.association(:devlog).target = by_id[comment.devlog_id] }
                    .group_by(&:devlog_id)
    end
  end

  def shown_comments
    visible = DevlogComment.by_authors_in_good_standing.where(devlog_id: ids)
    return visible if all_comments

    ranked = visible.select("devlog_comments.*, ROW_NUMBER() OVER (PARTITION BY devlog_comments.devlog_id " \
                            "ORDER BY devlog_comments.created_at DESC, devlog_comments.id DESC) AS rank")
    DevlogComment.from(ranked, :devlog_comments).where("rank <= ?", COMMENTS_SHOWN)
  end

  def mentions_by_record
    @mentions_by_record ||= begin
      records = devlogs + comments_by_devlog.values.flatten
      if records.empty?
        {}
      else
        Mention.where(mentioner: records).includes(:mentionable)
               .group_by { |m| [ m.mentioner_type, m.mentioner_id ] }
               .transform_values { |rows| rows.map(&:mentionable).compact }
      end
    end
  end
end
