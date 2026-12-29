# frozen_string_literal: true

# Every 30 seconds hands out the lists of connected shops that are due
# (capability marketplace-inbound): Inclamo::Marketplaces::Dispatch, and the
# looks at replies that did not take place (capability marketplace-replies):
# Inclamo::Marketplaces::Settle, and at answers everybody reads (capability
# rozetka-questions-and-reviews): Inclamo::Marketplaces::PublicChecks. Does nothing
# on an installation without a connected shop.
class Inclamo::Marketplaces::DispatchJob < ApplicationJob
  queue_as :scheduled_jobs

  # None waits for another to go well.
  def perform
    Inclamo::Marketplaces::Settle.dispatch
  ensure
    begin
      Inclamo::Marketplaces::Dispatch.call
    ensure
      Inclamo::Marketplaces::PublicChecks.dispatch
    end
  end
end
