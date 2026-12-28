# frozen_string_literal: true

# Several at the same moment, each with a database connection of its own. What
# they are to see has to be committed: such examples run outside a transaction
# (`self.use_transactional_tests = false`) and remove what they made.
module AtOnce
  # What each of the works comes to.
  def together(*works)
    ready = Queue.new
    threads = works.map { |work| apart { ready.pop && work.call } }
    works.size.times { ready << :go }
    threads.map(&:value)
  end

  # Holds the first still at its call of `method` on `object`, and lets the
  # second run meanwhile. Whether that one had to wait, and what both came to.
  def one_held(object, method, first, second)
    inside = Queue.new
    go_on = Queue.new
    allow(object).to receive(method).and_wrap_original do |original, *args, **named|
      if Thread.current[:to_be_held]
        Thread.current[:to_be_held] = nil
        inside << true
        go_on.pop(timeout: 10)
      end
      original.call(*args, **named)
    end
    held = apart { (Thread.current[:to_be_held] = true) && first.call }
    raise "Nobody has called #{method}" unless inside.pop(timeout: 10)

    other = apart { second.call }
    waited = other.join(0.5).nil?
    go_on << true
    [waited, held.value, other.value]
  end

  def apart(&)
    Thread.new { ActiveRecord::Base.connection_pool.with_connection(&) }
  end

  # The comments of an account and all that the specs of them make for it.
  def remove_account(account, *users)
    of_account = ->(models) { models.each { |model| model.where(account_id: account.id).delete_all } }
    of_account.call([Inclamo::MetaCommentSource, Inclamo::AiConnection])
    InboxMember.where(inbox_id: Inbox.where(account_id: account.id).select(:id)).delete_all
    AccessToken.where(owner_type: 'AgentBot', owner_id: AgentBot.where(account_id: account.id).select(:id)).delete_all
    AccessToken.where(owner: users).delete_all
    of_account.call([Inbox, AgentBot, WorkingHour, CannedResponse, Label, Channel::FacebookPage, Channel::Api, NotificationSetting, AccountUser])
    Account.where(id: account.id).delete_all
    User.where(id: users.map(&:id)).delete_all
  end
end

RSpec.configure { |config| config.include AtOnce }
