# frozen_string_literal: true

# Hands out the lists of connected shops that are due (capability
# marketplace-inbound), every 30 seconds: Inclamo::Marketplaces::Dispatch. Does
# nothing on an installation without a connected shop.
class Inclamo::Marketplaces::DispatchJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    Inclamo::Marketplaces::Dispatch.call
  end
end
