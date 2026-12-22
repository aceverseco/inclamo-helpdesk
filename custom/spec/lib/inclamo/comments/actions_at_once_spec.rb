# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/connected_comments')

# Two people, or two runs of one job, at the same moment (capability
# social-comments): one public reply and one private message reach the
# platform. Another thread sees only committed rows, so these examples run
# without the spec's wrapping transaction and remove what they made afterwards.
RSpec.describe 'Actions on a comment at the same moment' do
  include_context 'with a comment on a connected Page'

  self.use_transactional_tests = false

  let(:colleague) { create(:user, account: account, role: :agent).tap { |user| create(:inbox_member, inbox: store.inbox, user: user) } }
  let(:called) { Queue.new }
  let(:answer_now) { Queue.new }
  let(:threads) { [] }

  # The client is made once first: Chatwoot writes the installation's settings
  # into its table when they are first read, and that is not what is tried here.
  before { comment.comment_account.client }

  after do
    3.times { answer_now << true }
    threads.each { |thread| wait_for(thread) }
    purge
  end

  # A thread's own error is the example's, not the clean-up's.
  def wait_for(thread)
    thread.join(5)
  rescue StandardError
    nil
  end

  # Everything of the account, by account_id, with foreign keys off for the
  # session; then what has no account_id.
  def purge
    connection = ActiveRecord::Base.connection
    user_ids = AccountUser.where(account_id: account.id).pluck(:user_id)
    inbox_ids = Inbox.where(account_id: account.id).pluck(:id)
    connection.execute('SET session_replication_role = replica')
    [ContactInbox, InboxMember].each { |model| model.where(inbox_id: inbox_ids).delete_all }
    AccessToken.where(owner_type: 'User', owner_id: user_ids).delete_all
    connection.tables.each do |table|
      next unless connection.column_exists?(table, :account_id)

      connection.execute("DELETE FROM #{connection.quote_table_name(table)} WHERE account_id = #{account.id.to_i}")
    end
    User.where(id: user_ids).delete_all
    Account.where(id: account.id).delete_all
  ensure
    connection.execute('SET session_replication_role = origin')
  end

  # A call that is answered when the example lets it.
  def stub_slow_call(path, body)
    stub_request(:post, %r{\A#{Regexp.escape("#{MetaCommentsStubs::GRAPH}/#{MetaCommentsStubs::GRAPH_VERSION}/#{path}")}\?}).to_return do
      called << true
      answer_now.pop
      { status: 200, body: body.to_json }
    end
  end

  def in_thread(&block)
    Thread.new { ActiveRecord::Base.connection_pool.with_connection(&block) }.tap do |thread|
      thread.report_on_exception = false
      threads << thread
    end
  end

  def publish(message)
    in_thread { SendReplyJob.perform_now(message.id) }
  end

  def send_privately(user, text)
    in_thread do
      Inclamo::Comments::PrivateMessage.new(comment: Inclamo::Comment.find(comment.id), user: User.find(user.id)).perform(text: text).outcome
    rescue Inclamo::Comments::NotAllowed => e
      e.code
    end
  end

  describe 'the public reply' do
    let!(:message) { written }

    before { stub_slow_call("#{comment.external_id}/comments", { id: '18000000000000900' }) }

    it 'is published once when its job runs again during the call' do
      first = publish(message)
      called.pop
      publish(message).value

      expect(message.reload).to have_attributes(status: 'sent', source_id: nil)
      answer_now << true
      first.value

      expect(called).to be_empty
      expect(message.reload).to have_attributes(status: 'sent', source_id: '18000000000000900')
      expect(Inclamo::CommentAction.where(message: message).pluck(:outcome)).to eq(['done'])
    end

    it 'is published once when two runs start together' do
      2.times { answer_now << true }
      2.times.map { publish(message) }.each(&:value)

      expect(called.size).to eq(1)
      expect(message.reload.source_id).to eq('18000000000000900')
    end
  end

  describe 'the private message' do
    before { stub_slow_call("#{MetaCommentsStubs::PAGE_ID}/messages", { recipient_id: commenter_id, message_id: 'm_private_1' }) }

    it 'is refused to a second person during the call of the first' do
      first = send_privately(agent, 'Here is the lamp')
      called.pop

      expect(send_privately(colleague, 'And here is a rug').value).to eq('private_message_sent')
      answer_now << true
      expect(first.value).to eq('done')
      expect(called).to be_empty
      expect(page_inbox.messages.pluck(:content)).to eq(['Here is the lamp'])
    end

    it 'is sent once when two people send together' do
      people = [agent, colleague]
      2.times { answer_now << true }
      outcomes = people.map { |user| send_privately(user, 'Here is the lamp') }.map(&:value)

      expect(outcomes).to contain_exactly('done', 'private_message_sent')
      expect(called.size).to eq(1)
      expect(page_inbox.messages.count).to eq(1)
    end
  end
end
