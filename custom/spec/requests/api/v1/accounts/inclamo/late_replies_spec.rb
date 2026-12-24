# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/late_reply_helpers')

# Which requests may send a late reply (Inclamo::Meta::LateReplies), and the
# answer the notice over the composer shows.
RSpec.describe 'Late replies to Messenger and Instagram', type: :request do
  let(:account) { create(:account) }
  let(:inbox) { create_page_inbox_for(account) }
  let(:employee) { create(:user, account: account, role: :agent) }
  let(:bot) { create(:agent_bot, account: account) }
  let(:session) { employee.create_new_auth_token }
  let(:token) { { api_access_token: employee.access_token.token } }
  let(:mark) { Inclamo::Meta::LateReplies::MARK }
  let!(:late) { create_chat(inbox, wrote_at: 2.days.ago) }

  before do
    create(:inbox_member, inbox: inbox, user: employee)
    watch_meta
  end

  def path(chat, rest = 'messages')
    "/api/v1/accounts/#{account.id}/conversations/#{chat.display_id}/#{rest}"
  end

  def send_reply(chat, headers: session, listed: true, **params)
    approving(*(listed ? [account] : [])) do
      perform_enqueued_jobs(only: SendReplyJob) do
        post path(chat), params: { content: 'Your parcel is found' }.merge(params), headers: headers, as: :json
      end
    end
    response.parsed_body
  end

  def expect_refused(reason, &)
    expect(&).not_to change(Message, :count)
    expect(response).to have_http_status(:unprocessable_entity)
    expect(response.parsed_body['error']).to eq(I18n.t("inclamo.meta_replies.#{reason}"))
    expect(sent).to be_empty
  end

  describe 'a reply typed in the dashboard' do
    it 'is marked by the server and sent with the tag' do
      body = send_reply(late)

      expect(response).to have_http_status(:success)
      expect(Message.find(body['id'])).to have_attributes(status: 'sent', sender: employee, additional_attributes: { mark => true })
      expect(sent.sole).to include(LateReplyHelpers::TAG)
    end

    it 'is refused with the reason, and nothing is stored, without the approval or after seven days' do
      old = create_chat(inbox, wrote_at: 7.days.ago)
      silent = create_chat(inbox)

      expect_refused('not_approved') { send_reply(late, listed: false) }
      expect_refused('too_late') { send_reply(old) }
      expect_refused('never_wrote') { send_reply(silent) }
    end

    it 'keeps its mark when it is typed within 24 hours and sent after them' do
      recent = create_chat(inbox, wrote_at: 23.hours.ago)
      approving(account) { post path(recent), params: { content: 'Your parcel is found' }, headers: session, as: :json }
      travel 2.hours
      approving(account) { SendReplyJob.perform_now(response.parsed_body['id']) }

      expect(sent.sole).to include(LateReplyHelpers::TAG)
    end

    it 'leaves notes and other channels alone' do
      send_reply(create_chat(inbox, wrote_at: 30.days.ago), private: true)
      expect(response).to have_http_status(:success)

      website = create(:conversation, account: account, inbox: create(:inbox, account: account))
      create(:inbox_member, inbox: website.inbox, user: employee)
      send_reply(website)
      expect(response).to have_http_status(:success)
      expect(website.messages.last.additional_attributes).to eq({})
    end
  end

  describe 'everything else' do
    it "is refused late: an employee's access token, in either header, and a bot's" do
      expect_refused('typed_only') { send_reply(late, headers: token) }
      expect_refused('typed_only') { send_reply(late, headers: { Authorization: "Bearer #{employee.access_token.token}" }) }
      expect_refused('typed_only') { send_reply(late, headers: session.except('Authorization').merge(token)) }

      create(:agent_bot_inbox, agent_bot: bot, inbox: inbox)
      expect_refused('typed_only') { send_reply(late, headers: { api_access_token: bot.access_token.token }) }
    end

    it 'is refused late with any copy of the mark or of the tag a client sends' do
      forged = { mark => true, 'tag' => 'HUMAN_AGENT', 'messaging_type' => 'MESSAGE_TAG' }

      expect_refused('typed_only') do
        send_reply(late, headers: token, additional_attributes: forged, content_attributes: forged, template_params: forged, **forged.symbolize_keys)
      end
    end

    it 'is refused late when a session sends as a bot, for a rule or for a campaign' do
      expect_refused('typed_only') { send_reply(late, sender_type: 'AgentBot', sender_id: bot.id) }
      expect_refused('typed_only') { send_reply(late, content_attributes: { automation_rule_id: 1 }) }
      expect_refused('typed_only') { send_reply(late, campaign_id: 1) }
      expect_refused('typed_only') { send_reply(late, message_type: 'template') }
    end

    it 'is sent within 24 hours as before' do
      send_reply(create_chat(inbox, wrote_at: 1.hour.ago), headers: token)

      expect(response).to have_http_status(:success)
      expect(sent.sole).to include(messaging_type: 'RESPONSE')
    end

    it 'may still store what the network already has' do
      send_reply(late, headers: token, source_id: 'mid.sent-elsewhere')

      expect(response).to have_http_status(:success)
      expect(sent).to be_empty
    end
  end

  describe 'a new conversation that starts with a message' do
    def start(chat, listed: true)
      approving(*(listed ? [account] : [])) do
        params = { source_id: chat.contact_inbox.source_id, inbox_id: inbox.id, message: { content: 'Hello' } }
        post "/api/v1/accounts/#{account.id}/conversations", params: params, headers: session, as: :json
      end
    end

    it 'is not made late, and the reason is said' do
      expect { start(late) }.not_to change(Conversation, :count)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(response.parsed_body['error']).to eq(I18n.t('inclamo.meta_replies.typed_only'))
    end

    it 'is made within 24 hours of what the shopper wrote in another one' do
      recent = create_chat(inbox, wrote_at: 1.hour.ago)
      recent.update!(status: :resolved)

      expect { start(recent, listed: false) }.to change(Conversation, :count).by(1)
      expect(response).to have_http_status(:success)
    end
  end

  describe 'a retry' do
    def try_again(message, listed: true, **params)
      approving(*(listed ? [account] : [])) do
        perform_enqueued_jobs(only: SendReplyJob) { post path(late, "messages/#{message.id}/retry"), params: params, headers: session, as: :json }
      end
      message.reload
    end

    it "does not make an automatic reply an employee's, whatever the session" do
      message = create_reply(late, sender: bot, status: :failed, content_attributes: { mark => true, 'external_error' => 'Meta was down' })
      try_again(message, additional_attributes: { mark => true }, tag: 'HUMAN_AGENT')

      expect(message).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.meta_replies.typed_only'))
      expect(sent).to be_empty
    end

    it "sends an employee's own reply again, and decides about it again" do
      message = create_reply(late, typed: true, sender: employee, status: :failed)

      expect(try_again(message, listed: false)).to have_attributes(status: 'failed', external_error: I18n.t('inclamo.meta_replies.not_approved'))
      expect(sent).to be_empty
      expect(try_again(message)).to have_attributes(status: 'sent', source_id: 'mid.1')
      expect(sent.sole).to include(LateReplyHelpers::TAG)
    end
  end

  describe 'the window of a conversation' do
    def window(chat, listed: true, as: employee)
      approving(*(listed ? [account] : [])) do
        get "/api/v1/accounts/#{account.id}/inclamo/conversations/#{chat.display_id}/reply_window", headers: as.create_new_auth_token, as: :json
      end
      response.parsed_body
    end

    it 'is told to the members who may see the conversation' do
      freeze_time do
        chat = create_chat(inbox, wrote_at: 2.days.ago)

        expect(window(chat)).to eq('state' => 'late', 'reason' => nil, 'until' => 5.days.from_now.as_json, 'seconds_left' => 5.days.to_i)
        expect(window(chat, listed: false)).to eq('state' => 'closed', 'reason' => 'not_approved', 'until' => nil, 'seconds_left' => nil)
      end

      window(late, as: create(:user, account: account, role: :agent))
      expect(response).not_to have_http_status(:success)
    end

    it 'is empty for another channel' do
      website = create(:conversation, account: account, inbox: create(:inbox, account: account))
      create(:inbox_member, inbox: website.inbox, user: employee)

      expect(window(website).values).to all(be_nil)
      expect(response).to have_http_status(:success)
    end

    it 'and the conversation itself says whether it can be answered' do
      approving(account) { get "/api/v1/accounts/#{account.id}/conversations/#{late.display_id}", headers: session, as: :json }
      expect(response.parsed_body['can_reply']).to be(true)

      get "/api/v1/accounts/#{account.id}/conversations/#{late.display_id}", headers: session, as: :json
      expect(response.parsed_body['can_reply']).to be(false)
    end
  end
end
