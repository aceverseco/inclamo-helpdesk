# frozen_string_literal: true

# Every half hour, the access tokens of connected TikTok accounts that run out
# within Inclamo::Comments::Tiktok::TokenRenewal::MARGIN are renewed (capability
# social-comments). Does nothing on an installation without the app at TikTok. One
# account's failure does not stop the others.
class Inclamo::Comments::Tiktok::TokenRefreshJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    return unless Inclamo::Comments::Tiktok.configured?

    Inclamo::Comments::Tiktok::TokenRenewal.due.find_each do |authorization|
      Inclamo::Comments::Tiktok::TokenRenewal.call(authorization)
    rescue StandardError => e
      Rails.logger.error("[inclamo comments] the TikTok token of authorization #{authorization.id} could not be renewed: #{e.class.name}")
      ChatwootExceptionTracker.new(e, account: authorization.comment_account.account).capture_exception
    end
  end
end
