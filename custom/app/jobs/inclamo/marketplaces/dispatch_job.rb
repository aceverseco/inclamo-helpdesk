# frozen_string_literal: true

# Every 30 seconds hands out the lists of connected shops that are due
# (capability marketplace-inbound): Inclamo::Marketplaces::Dispatch, and the
# looks at replies that did not take place (capability marketplace-replies):
# Inclamo::Marketplaces::Settle. Does nothing on an installation without a
# connected shop.
class Inclamo::Marketplaces::DispatchJob < ApplicationJob
  queue_as :scheduled_jobs

  # Neither waits for the other to go well.
  def perform
    Inclamo::Marketplaces::Settle.dispatch
  ensure
    Inclamo::Marketplaces::Dispatch.call
  end
end
