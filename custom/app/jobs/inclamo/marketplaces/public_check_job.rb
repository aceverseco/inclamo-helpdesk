# frozen_string_literal: true

# Looks what became of the answers to one public question or review
# (Inclamo::Marketplaces::PublicChecks). A job that is lost is made up for by the
# dispatcher.
class Inclamo::Marketplaces::PublicCheckJob < ApplicationJob
  queue_as :medium

  def perform(entry_id)
    Inclamo::Marketplaces::PublicChecks.call(entry_id)
  end
end
