# frozen_string_literal: true

# Reads the comments of one setup from Meta (Inclamo::Meta::CommentRefresh). In
# a queue behind the private messages, which it must not hold up.
class Inclamo::Meta::CommentRefreshJob < ApplicationJob
  queue_as :low

  def perform(setup_id)
    setup = Inclamo::MetaCommentSource.find_by(id: setup_id)
    Inclamo::Meta::CommentRefresh.call(setup) if setup
  end
end
