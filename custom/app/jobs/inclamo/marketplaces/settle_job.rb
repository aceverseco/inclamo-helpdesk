# frozen_string_literal: true

# Looks what became of the replies of one marketplace dialog that nobody
# answered for (Inclamo::Marketplaces::Settle). A job that is lost is made up
# for by the dispatcher.
class Inclamo::Marketplaces::SettleJob < ApplicationJob
  queue_as :medium

  def perform(thread_id)
    Inclamo::Marketplaces::Settle.call(thread_id)
  end
end
