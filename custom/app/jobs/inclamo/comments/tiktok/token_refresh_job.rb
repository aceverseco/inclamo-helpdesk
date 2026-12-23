# frozen_string_literal: true

# Every half hour, the access tokens of connected TikTok accounts that run out
# within Inclamo::Comments::Tiktok::TokenRenewal::MARGIN are renewed (capability
# social-comments). Does nothing on an installation without the app at TikTok, and
# lets the tokens of an account run out that the comments of TikTok are not on for:
# they are renewed with its first call afterwards. One account's failure does not
# stop the others.
class Inclamo::Comments::Tiktok::TokenRefreshJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    return unless Inclamo::Comments::Tiktok.configured?

    Inclamo::Comments::Tiktok::TokenRenewal.due.find_each do |authorization|
      next unless Inclamo::Comments.offered_to?(authorization.comment_account.account_id, Inclamo::Comments::TIKTOK)

      Inclamo::Comments::Tiktok::TokenRenewal.call(authorization)
    rescue StandardError => e
      Rails.logger.error("[inclamo comments] the TikTok token of authorization #{authorization.id} could not be renewed: #{e.class.name}")
      ChatwootExceptionTracker.new(e, account: authorization.comment_account.account).capture_exception
    end
  end
end
