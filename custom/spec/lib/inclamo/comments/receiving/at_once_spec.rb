# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comments_stubs')

# An event beside a poll, and two events of one person at the same moment
# (docs/behavior/social-comments/spec.md, "A comment is received once").
# Another thread sees only committed rows, so these examples run without the
# spec's wrapping transaction and remove what they made afterwards.
RSpec.describe Inclamo::Comments::Receiving::Receive do
  include MetaCommentsStubs

  self.use_transactional_tests = false

  let(:page_id) { MetaCommentsStubs::PAGE_ID }
  let(:post_id) { "#{page_id}_10" }
  let(:account) { create(:account) }
  let(:comment_account) do
    create(:inclamo_comment_account, account: account, external_id: page_id, direct_inbox: connect_page(account), started_at: 2.days.ago)
  end
  let(:rows) { Inclamo::Comment.where(account_id: account.id) }

  around { |example| with_comments_on { example.run } }

  # The client is made once first: Chatwoot writes the installation's settings
  # into its table when they are first read, and that is not what is tried here.
  before do
    Inclamo::Comments::Mapping.create_inbox!(comment_account)
    comment_account.client
  end

  after { purge }

  # Everything of the account, by account_id, with foreign keys off for the
  # session; then what has no account_id.
  def purge
    connection = ActiveRecord::Base.connection
    inbox_ids = Inbox.where(account_id: account.id).pluck(:id)
    connection.execute('SET session_replication_role = replica')
    ContactInbox.where(inbox_id: inbox_ids).delete_all
    connection.tables.each do |table|
      next unless connection.column_exists?(table, :account_id)

      connection.execute("DELETE FROM #{connection.quote_table_name(table)} WHERE account_id = #{account.id.to_i}")
    end
    Account.where(id: account.id).delete_all
  ensure
    connection.execute('SET session_replication_role = origin')
  end

  # The post is read just before a comment is written: it is answered when every
  # thread asked for it, so all of them write at once.
  def stub_post_for(count)
    asked = Queue.new
    stub_request(:get, %r{\A#{Regexp.escape("#{MetaCommentsStubs::GRAPH}/#{MetaCommentsStubs::GRAPH_VERSION}/#{post_id}")}\?}).to_return do
      asked << true
      deadline = 5.seconds.from_now
      sleep(0.01) until asked.size >= count || Time.current > deadline
      { status: 200, body: { id: post_id, message: 'Our new desk lamp', created_time: 2.hours.ago.iso8601, is_published: true }.to_json }
    end
    asked
  end

  def remote(id, text)
    Inclamo::Comments::Remote::Comment.new(external_id: id, post_external_id: post_id, author_id: '5000000000000001', author_name: 'Jamie Example',
                                           text: text, written_at: 1.minute.ago)
  end

  # What each of the threads answered.
  def receive_at_once(*comments)
    threads = comments.zip(%i[webhook poll]).map do |comment, source|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          described_class.new(Inclamo::CommentAccount.find(comment_account.id), comment, source: source).call
        end
      end
    end
    threads.map(&:value)
  end

  it 'writes a comment that an event and a poll bring together once' do
    asked = stub_post_for(2)

    results = receive_at_once(remote("#{post_id}_1", 'How much is the lamp?'), remote("#{post_id}_1", 'How much is the lamp?'))

    expect(asked.size).to eq(2)
    expect(results).to contain_exactly(:received, :known)
    expect(rows.count).to eq(1)
    expect(Message.incoming.where(account_id: account.id).pluck(:content)).to eq(['How much is the lamp?'])
  end

  it 'puts two comments one person wrote together into one conversation' do
    asked = stub_post_for(2)

    results = receive_at_once(remote("#{post_id}_1", 'How much is the lamp?'), remote("#{post_id}_2", 'And the shade?'))

    expect(asked.size).to eq(2)
    expect(results).to eq(%i[received received])
    expect(rows.map(&:thread_id).uniq.size).to eq(1)
    expect(Conversation.where(account_id: account.id).count).to eq(1)
    expect(Message.incoming.where(account_id: account.id).pluck(:content)).to contain_exactly('How much is the lamp?', 'And the shade?')
  end
end
