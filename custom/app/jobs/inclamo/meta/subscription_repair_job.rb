# frozen_string_literal: true

# Every hour, the Pages with comments set up whose subscription is not known to
# be right (Inclamo::MetaCommentSource#subscription_due?): Meta refused it,
# nobody has looked for a day, or the account is no longer offered comments and
# the Page still sends them. Nothing to look at is one query.
class Inclamo::Meta::SubscriptionRepairJob < ApplicationJob
  queue_as :scheduled_jobs

  def perform
    due = Inclamo::MetaCommentSource.includes(inbox: :channel).find_each.select(&:subscription_due?)
    due.map { |setup| setup.inbox.channel.page_id }.uniq.each { |page_id| Inclamo::Meta::SubscriptionJob.perform_later(page_id) }
  end
end
