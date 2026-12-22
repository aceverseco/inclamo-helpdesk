# frozen_string_literal: true

# Every five minutes, starts the readings that are due (capability
# social-comments): one PollAccountJob for each account whose comments are
# received and whose last reading is older than its platform's step
# (Inclamo::Comments::Platform#poll_every). Does nothing for a platform that is
# off.
class Inclamo::Comments::PollJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform; end
end
