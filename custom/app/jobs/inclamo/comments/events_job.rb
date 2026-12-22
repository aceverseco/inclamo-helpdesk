# frozen_string_literal: true

# The comment events of one verified Meta webhook (capability
# social-comments), processed off the request. `entries` is what
# Inclamo::Comments::Events took out of it: { "id" => the account's id on the
# platform, "time" => ..., "changes" => [{ "field" => ..., "value" => ... }] },
# as Meta sent them, with string keys.
#
# The arguments hold comments and their authors' names, so they are never
# logged (log_arguments), and a failure must not reach Sidekiq, which prints a
# failed job's arguments.
class Inclamo::Comments::EventsJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  def perform(_platform, _entries); end
end
