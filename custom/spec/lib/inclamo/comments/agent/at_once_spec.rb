# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/connected_comments')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Two turns, or two people, at the same moment (docs/behavior/social-comments/agent.md):
# of two actions only one gets the last place under a limit, and a draft is sent
# once. Another thread sees only committed rows, so these examples run without
# the spec's wrapping transaction and remove what they made afterwards.
RSpec.describe 'The AI agent in the comments at the same moment' do # rubocop:disable RSpec/DescribeClass
  include_context 'with a comment on a connected Page'
  include AiServiceStubs

  self.use_transactional_tests = false

  let(:connection) { connect_ai_agent(account, [store.inbox]) }
  let(:bot) { AgentBot.find(connection.agent_bot_id) }
  let(:first) { given('How much?') }
  let(:second) { given('Is it in stock?') }

  before do
    resolve_ai_service_publicly
    stub_ai_personas
    create(:inclamo_comment_agent, account: account, agent_bot: bot)
    create(:inclamo_comment_mode, account: account, category: 'wants_to_buy', mode: 'auto', automatic_replies: true)
    # The client is made once first: Chatwoot writes the installation's settings
    # into its table when they are first read.
    store.client
    [first, second]
  end

  after { purge }

  # Everything of the account, by account_id, with foreign keys off for the
  # session; then what has no account_id.
  def purge
    connection = ActiveRecord::Base.connection
    user_ids = AccountUser.where(account_id: account.id).pluck(:user_id)
    inbox_ids = Inbox.where(account_id: account.id).pluck(:id)
    bot_ids = AgentBot.where(account_id: account.id).pluck(:id)
    connection.execute('SET session_replication_role = replica')
    [ContactInbox, InboxMember, AgentBotInbox].each { |model| model.where(inbox_id: inbox_ids).delete_all }
    AccessToken.where(owner_type: 'User', owner_id: user_ids).or(AccessToken.where(owner_type: 'AgentBot', owner_id: bot_ids)).delete_all
    connection.tables.each do |table|
      next unless connection.column_exists?(table, :account_id)

      connection.execute("DELETE FROM #{connection.quote_table_name(table)} WHERE account_id = #{account.id.to_i}")
    end
    User.where(id: user_ids).delete_all
    Account.where(id: account.id).delete_all
  ensure
    connection.execute('SET session_replication_role = origin')
  end

  # Another person's comment, with its turn.
  def given(text)
    comment = create(:inclamo_comment, thread: create(:inclamo_comment_thread, commented_post: commented_post), text: text)
    Inclamo::Comments::Agent::Turns.admit!(comment)
    comment
  end

  def at_once(*blocks)
    gate = Queue.new
    threads = blocks.map do |block|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          gate.pop
          block.call
        end
      end
    end
    blocks.each { gate << true }
    threads.map(&:value)
  end

  def reply(comment, text)
    lambda do
      request = Inclamo::Comments::Agent::Request.new(comment_id: comment.id, category: 'wants_to_buy', language: 'en', action: 'reply', text: text)
      conversation = Conversation.find(comment.thread.conversation_id)
      Inclamo::Comments::Agent::Decision.new(conversation: conversation, request: request).call.as_json
    end
  end

  # Both turns have asked everything else and stand before the lock when the
  # first of them takes it, and the lock is held for a while.
  def meet_at_the_lock
    waiting = Queue.new
    allow(Inclamo::Comments::Agent::Pace).to receive(:new).and_wrap_original do |original, *args|
      sleep 0.2
      original.call(*args)
    end
    allow(Inclamo::Comments::Agent::Topics).to receive(:off?) do
      waiting << true
      deadline = 5.seconds.from_now
      sleep(0.01) until waiting.size >= 2 || Time.current > deadline
      false
    end
  end

  it 'gives the last place of an hour under a post to one of two turns' do
    others = Array.new(19) { create(:inclamo_comment, thread: create(:inclamo_comment_thread, commented_post: commented_post)) }
    others.each { |one| create(:inclamo_comment_proposal, :published, comment: one, publish_at: 30.minutes.ago) }
    meet_at_the_lock

    answers = at_once(reply(first, 'It is 49 pounds.'), reply(second, 'Yes, in stock.'))

    expect(answers.pluck(:outcome)).to contain_exactly('done', 'refused')
    expect(answers.pluck(:reason).compact).to eq(['limit'])
    expect(Inclamo::CommentProposal.replies.out.where(account_id: account.id).count).to eq(20)
  end

  it 'gives the last turn under a ceiling to one of two comments' do
    ceiling = Inclamo::Comments::Agent::Stops::Ceiling.new('turns_hour', 1.hour, Inclamo::CommentTurn.where(account_id: account.id).count + 1)
    stub_const("#{Inclamo::Comments::Agent::Stops}::CEILINGS", [ceiling])
    comments = Array.new(2) { create(:inclamo_comment, thread: create(:inclamo_comment_thread, commented_post: commented_post)) }
    allow(Inclamo::Comments::Agent::Stops).to receive(:reached).and_wrap_original do |original, *args|
      original.call(*args).tap { sleep 0.3 }
    end

    at_once(*comments.map { |one| -> { Inclamo::Comments::Agent::Turns.admit!(Inclamo::Comment.find(one.id)) } })

    expect(Inclamo::CommentTurn.where(comment_id: comments.map(&:id)).pluck(:state)).to contain_exactly('open', 'passed')
  end

  it 'publishes both of two replies ready in the same second, twenty seconds apart' do
    meet_at_the_lock

    answers = at_once(reply(first, 'It is 49 pounds.'), reply(second, 'Yes, in stock.'))

    expect(answers.pluck(:outcome)).to eq(%w[done done])
    moments = Inclamo::CommentProposal.where(account_id: account.id).order(:publish_at).pluck(:publish_at)
    expect(moments.last - moments.first).to be_within(1).of(20)
  end

  it 'takes the same action of one comment once' do
    meet_at_the_lock

    answers = at_once(reply(first, 'It is 49 pounds.'), reply(first, 'It costs 49 pounds.'))

    expect(answers.first).to eq(answers.last)
    expect(Inclamo::CommentProposal.where(account_id: account.id).count).to eq(1)
  end

  it 'lets one of two people send a draft' do
    draft = create(:inclamo_comment_proposal, comment: first)
    people = Array.new(2) { create(:user, account: account, role: :agent) }

    answers = at_once(*people.map do |user|
      lambda do
        Inclamo::Comments::Agent::Drafts.new(Inclamo::CommentProposal.find(draft.id), user).send_out!.state
      rescue Inclamo::Comments::NotAllowed => e
        e.code
      end
    end)

    expect(answers).to contain_exactly('taken', 'draft_decided')
    expect(Message.outgoing.where(account_id: account.id).count).to eq(1)
  end
end
