# frozen_string_literal: true

require 'rails_helper'

# Replies do not leave for a marketplace yet: nobody may take one for sent.
RSpec.describe Inclamo::Marketplaces::SendService do
  let(:account) { create(:account, locale: 'uk') }
  let(:connection) { create(:inclamo_marketplace_connection, :with_inbox, account: account) }
  let(:conversation) { create(:conversation, account: account, inbox: connection.inbox) }

  def reply(**)
    create(:message, account: account, inbox: connection.inbox, conversation: conversation, message_type: :outgoing, content: 'Hello', **)
  end

  it "fails a reply with the reason in the account's language, and sends no email instead" do
    message = reply
    allow(Messages::SendEmailNotificationService).to receive(:new)

    SendReplyJob.perform_now(message.id)

    expect(message.reload).to have_attributes(status: 'failed', source_id: nil)
    expect(message.external_error).to start_with('Звідси відповіді на Prom.ua ще не надсилаються')
    expect(Messages::SendEmailNotificationService).not_to have_received(:new)
  end

  it 'has the reason in English for a language without its own' do
    account.update!(locale: 'fr')
    message = reply

    SendReplyJob.perform_now(message.id)

    expect(message.reload.external_error).to start_with('Replies do not leave for Prom.ua')
  end

  it 'leaves a private note alone' do
    note = reply(private: true)

    SendReplyJob.perform_now(note.id)

    expect(note.reload).not_to be_failed
  end
end
