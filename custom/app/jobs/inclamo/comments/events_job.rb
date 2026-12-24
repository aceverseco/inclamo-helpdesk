# frozen_string_literal: true

# The comment events of one verified Meta webhook (capability
# social-comments), processed off the request
# (Inclamo::Comments::Receiving::Webhook). `entries` is what
# Inclamo::Comments::Events took out of it: { "id" => the account's id on the
# platform, "time" => ..., "changes" => [{ "field" => ..., "value" => ... }] },
# as Meta sent them, with string keys.
#
# Only the changes that could not be taken are tried again: a comment that may
# be a reply of ours still on its way, a platform that does not answer. Once the
# attempts are used up they are left to the polls.
#
# The arguments hold comments and their authors' names, so they are never
# logged (log_arguments), and a failure must not reach Sidekiq, which prints a
# failed job's arguments.
class Inclamo::Comments::EventsJob < ApplicationJob
  queue_as :default
  self.log_arguments = false

  # The waits are 3 and 18 seconds, 1.5, 4, 10 and 22 minutes, 40 minutes.
  ATTEMPTS = 8

  # What failed outside the work on a single change: the database, for one.
  retry_on StandardError, wait: :polynomially_longer, attempts: ATTEMPTS do |job, error|
    Inclamo::Comments::Receiving.log(:error, "a webhook was not taken after #{job.executions} attempts: #{error.class.name}")
  end

  def perform(platform, entries, attempt = 1)
    left = entries.filter_map do |entry|
      changes = Inclamo::Comments::Receiving::Webhook.new(platform, entry).call
      entry.merge('changes' => changes) if changes.any?
    end
    return if left.empty?
    return given_up(platform, left) if attempt >= ATTEMPTS

    self.class.set(wait: ((attempt**4) + 2).seconds).perform_later(platform, left, attempt + 1)
  end

  private

  def given_up(platform, entries)
    count = entries.sum { |entry| entry['changes'].size }
    Inclamo::Comments::Receiving.log(:error, "#{count} #{platform} events were not taken after #{ATTEMPTS} attempts")
  end
end
