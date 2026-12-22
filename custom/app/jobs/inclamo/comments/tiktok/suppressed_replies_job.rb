# frozen_string_literal: true

# Every five minutes, the replies that TikTok took and does not show are marked
# (Inclamo::Comments::Tiktok::SuppressedReplies), and what TikTok's events said of
# comments more than a month ago is forgotten. Does nothing while the platform is
# off.
class Inclamo::Comments::Tiktok::SuppressedRepliesJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    return unless Inclamo::Comments.enabled?(Inclamo::Comments::TIKTOK)

    Inclamo::Comments::Tiktok::SuppressedReplies.check
    Inclamo::TiktokCommentState.where(updated_at: ..Inclamo::TiktokCommentState::KEPT_FOR.ago).in_batches(&:delete_all)
  end
end
