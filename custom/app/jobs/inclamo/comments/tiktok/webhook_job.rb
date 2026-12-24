# frozen_string_literal: true

# Every hour, and after a TikTok account is connected, TikTok is asked where it
# sends the app's comment events, and told this installation's address when it has
# none (Inclamo::Comments::Tiktok::WebhookRegistration).
class Inclamo::Comments::Tiktok::WebhookJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::Comments::Tiktok::WebhookRegistration.sync
  end
end
