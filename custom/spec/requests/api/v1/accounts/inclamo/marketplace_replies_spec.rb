# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_conversations')

# A teammate's reply from the page to a marketplace, and Retry, through
# Chatwoot's own requests and jobs (capability marketplace-replies).
RSpec.describe 'Marketplace replies', type: :request do
  include_context 'with a dialog to answer'

  let(:admin) { create(:user, account: account, role: :administrator) }
  let(:path) { "/api/v1/accounts/#{account.id}/conversations/#{conversation.display_id}/messages" }

  def ask(path, **params)
    post path, params: params, headers: admin.create_new_auth_token, as: :json
    expect(response).to have_http_status(:success)
    response.parsed_body
  end

  # What waits to be sent leaves now.
  def send_waiting
    perform_enqueued_jobs(only: SendReplyJob)
  end

  it 'leaves for the platform and is shown as sent' do
    id = ask(path, content: 'Yes, it is')['id']
    send_waiting

    expect(arrived).to eq(['Yes, it is'])
    expect(Message.find(id)).to have_attributes(status: 'sent', source_id: 'm2')
  end

  it 'keeps a private note here' do
    ask(path, content: 'Ask the warehouse', private: true)
    send_waiting

    expect(calls).to be_empty
  end

  # The page says "sent" from then on, and nobody runs a job that was never queued.
  it 'is shown as failed again when the process stops after Retry was pressed' do
    sending.turns << Inclamo::Marketplaces::Error::Refused.new(nil, reason: 'Not this word')
    message = Message.find(ask(path, content: 'Yes, it is')['id'])
    send_waiting
    expect(message.reload).to be_failed
    allow(SendReplyJob).to receive(:perform_later).and_raise(Errno::ECONNREFUSED)
    post "#{path}/#{message.id}/retry", headers: admin.create_new_auth_token, as: :json
    expect(message.reload).to be_sent

    dispatch_after(6.minutes)

    expect(message.reload).to have_attributes(status: 'failed', external_error: start_with('The reply is not in the dialog'))
  end

  it 'sends what is left once, however often Retry is pressed' do
    rules_of_the_market(split: true, text_limit: 20)
    sending.turns.push(nil, Inclamo::Marketplaces::Error::Refused.new(nil, reason: 'Not this word'))
    id = ask(path, content: 'First sentence. Second sentence.')['id']
    send_waiting
    expect(Message.find(id)).to have_attributes(status: 'failed', external_error: end_with('1 of 2 parts were sent. Sending again sends the rest.'))

    2.times { ask("#{path}/#{id}/retry") }
    send_waiting
    ask("#{path}/#{id}/retry")
    send_waiting

    expect(arrived).to eq(['First sentence.', 'Second sentence.'])
    expect(Message.find(id)).to have_attributes(status: 'sent', external_error: nil, source_id: 'm3')
  end
end
