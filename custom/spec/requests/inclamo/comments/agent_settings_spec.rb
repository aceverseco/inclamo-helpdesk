# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/agent_in_comments')

# The store's switch "AI answers comments", the modes of the categories, and
# what stops the agent (docs/behavior/social-comments/agent.md).
RSpec.describe 'The settings of the AI agent in the comments' do
  include_context 'with a comment on a connected Page'
  include AiServiceStubs
  include ActiveJob::TestHelper

  let(:website) { create(:channel_widget, account: account).inbox }
  let(:connection) { connect_ai_agent(account, [website]) }
  let(:bot) { AgentBot.find(connection.agent_bot_id) }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let(:told) { [] }

  before { resolve_ai_service_publicly }

  def section(verb, path, user: administrator, **params)
    public_send(verb, "/api/v1/accounts/#{account.id}/inclamo/comments/#{path}", params: params, headers: user.create_new_auth_token, as: (:json unless verb == :get))
    response.parsed_body
  end

  # A person's comment as the platform's event brings it.
  def comes(text, author: '6000000000000001')
    stub_graph(:get, commented_post.external_id, { id: commented_post.external_id, message: 'Our new desk lamp', is_published: true })
    id = "#{MetaCommentsStubs::PAGE_ID}_#{Inclamo::Comment.maximum(:id).to_i + 100}"
    remote = Inclamo::Comments::Remote::Comment.new(external_id: id, post_external_id: commented_post.external_id, author_id: author, author_name: 'Robin Example',
                                                    text: text, written_at: Time.current)
    expect(Inclamo::Comments::Receiving::Receive.new(Inclamo::CommentAccount.find(store.id), remote, source: :webhook).call).to eq(:received)
    Inclamo::Comment.known('facebook', id).thread.conversation
  end

  describe 'the switch' do
    before do
      store
      connection
      stub_ai_inbox_change(told: told)
    end

    it 'is off at first: comments are the team\'s, and none is Pending' do
      expect(section(:get, 'agent')).to include('enabled' => false, 'available' => true, 'changed_by' => nil, 'stops' => [])
      expect(comes('How much?')).to be_open
      expect(Inclamo::CommentTurn.count).to eq(0)
    end

    it 'gives the agent the comments inbox beside its own, and takes it back with every comment that waits' do
      expect(section(:put, 'agent', enabled: true)).to include('enabled' => true, 'changed_by' => { 'id' => administrator.id, 'name' => administrator.name })
      expect(told).to eq([[website.id, store.inbox_id]])
      expect(connection.reload.answering_inbox_ids).to eq([website.id, store.inbox_id])

      waiting = comes('How much?')
      expect(waiting).to be_pending
      expect(waiting.reload).to have_attributes(ai_assignee: bot)

      expect(section(:put, 'agent', enabled: false)).to include('enabled' => false)
      expect(told.last).to eq([website.id])
      expect(waiting.reload).to have_attributes(status: 'open', ai_assignee: nil)
      expect(comes('And now?', author: '6000000000000002')).to be_open
      expect(connection.reload.answering_inbox_ids).to eq([website.id])
    end

    it 'gives the agent a comment written into a resolved conversation again' do
      section(:put, 'agent', enabled: true)
      conversation = comes('How much?')
      conversation.resolved!

      expect(comes('And the shade?').reload).to have_attributes(id: conversation.id, status: 'pending')
      conversation.reload.resolved!
      Inclamo::CommentAgent.update_all(enabled: false)
      expect(comes('And in black?').reload).to have_attributes(id: conversation.id, status: 'open')
    end

    it 'takes the comments back at once when the AI service does not answer, and asks it again later' do
      section(:put, 'agent', enabled: true)
      waiting = comes('How much?')
      stub_ai_inbox_change(status: 503)

      expect(section(:put, 'agent', enabled: false)).to include('enabled' => false)
      expect(waiting.reload).to be_open
      expect(comes('And now?', author: '6000000000000002')).to be_open

      stub_ai_inbox_change(told: told)
      perform_enqueued_jobs(only: Inclamo::Comments::Agent::SyncInboxesJob)
      expect(told.last).to eq([website.id])
      expect(connection.reload.answering_inbox_ids).to eq([website.id])
    end

    it 'stays off when the AI service refuses or does not answer, or no agent is connected' do
      stub_ai_inbox_change(status: 422, body: { error: 'no_comments', message: 'Not on this plan' })
      expect(section(:put, 'agent', enabled: true)).to include('error' => 'agent_refused', 'reason' => 'Not on this plan')
      stub_ai_inbox_change(status: 503)
      expect(section(:put, 'agent', enabled: true)['error']).to eq('agent_not_answered')
      expect(response).to have_http_status(:bad_gateway)
      expect(section(:get, 'agent')).to include('enabled' => false)

      connection.update!(state: 'disconnected')
      expect(section(:put, 'agent', enabled: true)['error']).to eq('agent_not_connected')
      expect(section(:get, 'agent')).to include('available' => false)
    end

    it 'stays on when it is turned on again while the inboxes are being changed' do
      section(:put, 'agent', enabled: true)
      waiting = comes('How much?')
      allow(Inclamo::Comments::Agent::Inboxes).to receive(:call).and_raise(Inclamo::Ai::Error::Busy, 'busy')

      expect(section(:put, 'agent', enabled: true)['error']).to eq('agent_busy')

      expect(section(:get, 'agent')).to include('enabled' => true)
      expect(waiting.reload).to be_pending
    end

    it 'gives no turn to a comment that is received as it is turned off' do
      section(:put, 'agent', enabled: true)
      # The switch is read as on, and turned off before the comment takes its turn.
      allow(Inclamo::CommentAgent).to receive(:on_for).and_wrap_original do |original, *args, **options|
        original.call(*args, **options).tap { Inclamo::CommentAgent.where(account_id: account.id).update_all(enabled: false, agent_bot_id: nil) }
      end

      expect(comes('How much?')).to be_open
      expect(Inclamo::CommentTurn.count).to eq(0)
    end

    it "is an administrator's" do
      expect(section(:put, 'agent', user: agent, enabled: true)['error']).to eq('forbidden')
      expect(section(:put, 'agent')['error']).to eq('switch_missing')
      expect(section(:get, 'agent', user: agent)).to include('enabled' => false)
    end

    it 'leaves the choice of the other inboxes to the AI agent page, and that page leaves it the comments' do
      section(:put, 'agent', enabled: true)
      url = "/api/v1/accounts/#{account.id}/inclamo/ai/connection"
      other = create(:channel_widget, account: account).inbox

      patch url, params: { inbox_ids: [other.id] }, headers: administrator.create_new_auth_token, as: :json

      expect(response.parsed_body['connection']['inbox_ids']).to eq([other.id])
      expect(response.parsed_body['inboxes'].pluck('id')).not_to include(store.inbox_id)
      expect(told.last).to contain_exactly(other.id, store.inbox_id)
      expect(connection.reload.answering_inbox_ids).to contain_exactly(other.id, store.inbox_id)
      patch url, params: { inbox_ids: [store.inbox_id] }, headers: administrator.create_new_auth_token, as: :json
      expect(response.parsed_body['error']).to eq('invalid_inbox')
    end

    it 'gives a comments inbox made later to the agent too, and an agent connected anew none' do
      section(:put, 'agent', enabled: true)
      instagram = create(:inclamo_comment_account, :instagram, account: account, direct_inbox: page_inbox)
      Inclamo::Comments::Mapping.create_inbox!(instagram)

      perform_enqueued_jobs(only: Inclamo::Comments::Agent::SyncInboxesJob)
      expect(connection.reload.answering_inbox_ids).to contain_exactly(website.id, store.inbox_id, instagram.inbox_id)

      connection.update!(agent_bot_id: create(:agent_bot, account: account).id)
      expect(section(:get, 'agent')).to include('enabled' => false)
    end
  end

  describe 'the modes' do
    def mode(category)
      section(:get, 'agent')['modes'].find { |one| one['category'] == category }
    end

    it 'start as the section has them' do
      modes = section(:get, 'agent')['modes'].to_h { |one| one.values_at('category', 'mode') }

      expect(modes).to eq('spam' => 'auto', 'scam' => 'auto', 'abuse' => 'auto', 'wants_to_buy' => 'auto', 'product_question' => 'draft', 'praise' => 'auto',
                          'order_question' => 'draft', 'personal_data' => 'auto', 'complaint' => 'team_only', 'threat' => 'team_only', 'competitor' => 'team_only',
                          'other_language' => 'team_only', 'other' => 'team_only')
      expect(section(:get, 'agent')['modes'].pluck('automatic_replies')).to all(be(false))
    end

    it 'are changed by an administrator, who is named with the time' do
      section(:put, 'agent/modes/praise', mode: 'team_only')

      expect(mode('praise')).to include('mode' => 'team_only', 'changed_by' => include('id' => administrator.id), 'changed_at' => be_present)
      expect(section(:put, 'agent/modes/praise', user: agent, mode: 'auto')['error']).to eq('forbidden')
      expect(section(:put, 'agent/modes/gossip', mode: 'auto')['error']).to eq('unknown_category')
      expect(response).to have_http_status(:not_found)
      expect(section(:put, 'agent/modes/praise', mode: 'loud')['error']).to eq('unknown_mode')
      expect(section(:put, 'agent/modes/praise')['error']).to eq('unknown_mode')
    end

    it 'take automatic replies off with the mode that made them' do
      create(:inclamo_comment_mode, account: account, category: 'wants_to_buy', mode: 'auto', automatic_replies: true)

      section(:put, 'agent/modes/wants_to_buy', mode: 'draft')
      expect(mode('wants_to_buy')).to include('mode' => 'draft', 'automatic_replies' => false)
      expect(section(:put, 'agent/modes/wants_to_buy', mode: 'auto')['modes']).to include(include('category' => 'wants_to_buy', 'automatic_replies' => false))
    end
  end
end
