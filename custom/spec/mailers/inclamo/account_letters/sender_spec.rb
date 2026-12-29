# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/website_account_notices')
require Rails.root.join('custom/spec/support/website_accounts_not_migrated')

# Whose address the letters of an account carry that the installation's own mail
# server sends (Inclamo::AccountLetters::Sender).
RSpec.describe Inclamo::AccountLetters::Sender do
  include_context 'with the app told of website accounts'

  let(:sender) { 'hello@example.test' }
  let(:support) { 'support@fancy-shop.test' }
  # Its answers from a chat go out by e-mail: it has a domain.
  let(:account) { website_account(name: 'Example Shop', support_email: support, domain: 'site.example') }
  let(:agent) { create(:user, account: account, display_name: 'Hugh') }
  let(:conversation) { create(:conversation, account: account, inbox: account.inboxes.first, assignee: agent) }

  around do |example|
    with_modified_env(SMTP_ADDRESS: 'mail.example.test', MAILER_SENDER_EMAIL: "Example Helpdesk <#{sender}>") { example.run }
  end

  # As every account of an installation has it.
  before { account.enable_features!(:inbound_emails) }

  def transcript
    ConversationReplyMailer.with(account: account).conversation_transcript(conversation, 'a@one.example').message
  end

  def answer
    create(:message, conversation: conversation, account: account, message_type: :outgoing, sender: agent)
  end

  def answer_from_a_chat
    ConversationReplyMailer.with(account: account).reply_with_summary(conversation, answer.id).message
  end

  def answer_from_a_mailbox(**channel)
    inbox = create(:channel_email, account: account, email: 'help@fancy-shop.test', imap_enabled: false, **channel).inbox
    conversation.update!(inbox: inbox)
    ConversationReplyMailer.with(account: account).email_reply(answer).message
  end

  # From, whom the mail server is told it is from, and where an answer goes.
  def addresses(letter)
    [letter.from, letter.smtp_envelope_from, letter.reply_to]
  end

  context 'when the account belongs to a website' do
    it 'sends a transcript and an answer from a chat with the installation\'s address, and an answer goes to the account\'s own' do
      [transcript, answer_from_a_chat].each { |letter| expect(addresses(letter)).to eq([[sender], sender, [support]]) }
    end

    it 'sends an answer from an inbox of e-mail without a mail server of its own so too' do
      expect(addresses(answer_from_a_mailbox)).to eq([[sender], sender, [support]])
      # Its mail is read where it arrives, so an answer goes there.
      expect(addresses(answer_from_a_mailbox(email: 'post@fancy-shop.test', imap_enabled: true))).to eq([[sender], sender, ['post@fancy-shop.test']])
    end

    it 'does so by Chatwoot\'s newer way of naming a sender' do
      account.enable_features!(:reply_mailer_migration)

      expect(addresses(answer_from_a_chat)).to eq([[sender], sender, [support]])
      expect(addresses(answer_from_a_mailbox(verified_for_sending: true)).first(2)).to eq([[sender], sender])
    end

    it 'leaves an answer where Chatwoot sends it while the account has no address of its own' do
      account.update!(support_email: nil)

      expect(addresses(transcript)).to eq([[sender], sender, nil])
      expect(addresses(answer_from_a_chat)).to eq([[sender], sender, ["reply+#{conversation.uuid}@site.example"]])
    end

    it 'leaves an inbox with a mail server of its own its address' do
      own = { smtp_enabled: true, smtp_address: 'mail.fancy-shop.test', smtp_port: 587, smtp_login: 'shop', smtp_password: 'shop' }

      expect(addresses(answer_from_a_mailbox(**own)).first(2)).to eq([['help@fancy-shop.test'], 'help@fancy-shop.test'])
    end

    it 'shows the account\'s own names, in one line and as nothing but a name' do
      expect(transcript[:from].to_s).to eq("Hugh from #{conversation.inbox.name} <#{sender}>")

      agent.update!(display_name: "Big \"Bank\" <x@bigbank.example>,\r\nBcc: victim@x.test\r\n")
      conversation.inbox.update!(sender_name_type: :friendly, business_name: "Fancy\r\nCc: victim@x.test")
      letter = answer_from_a_chat

      expect([addresses(letter), letter.cc, letter.bcc]).to eq([[[sender], sender, [support]], nil, nil])
      head = letter.encoded.split("\r\n\r\n").first
      expect(head.scan(/^(?:From|Reply-To|Cc|Bcc):/i)).to contain_exactly('From:', 'Reply-To:')
    end
  end

  context 'when the account belongs to a store' do
    let(:account) { create(:account, name: 'Example Shop', support_email: support, domain: 'site.example') }
    let(:conversation) { create(:conversation, account: account, assignee: agent) }

    it 'sends its letters with the store\'s address' do
      expect(addresses(transcript)).to eq([[support], support, nil])
      expect(addresses(answer_from_a_chat)).to eq([[support], support, ["reply+#{conversation.uuid}@site.example"]])
      expect(addresses(answer_from_a_mailbox).first(2)).to eq([[support], support])
    end

    context 'when a new image runs before its migrations' do
      include_context 'without the table of website accounts'

      it 'does so still' do
        expect(addresses(transcript)).to eq([[support], support, nil])
      end
    end
  end
end
