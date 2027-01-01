# frozen_string_literal: true

# Once a minute, the store app is told of the website accounts it does not
# know as they are (Inclamo::WebsiteAccountNotices). Two runs at once do no
# harm: each account is one worker's while it is told.
class Inclamo::WebsiteAccountNoticesJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::WebsiteAccountNotices::Run.new.call
  end
end
