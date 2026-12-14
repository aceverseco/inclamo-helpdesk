# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Ai::Calls::SlackThread do
  describe 'numbers, email addresses and links' do
    def scrub(text)
      described_class.scrub(text)
    end

    it 'removes a phone number however it is written' do
      [
        '+15550100001', '+1 555 010 0001', '555 010 0001', '(555) 010-0001', '555.010.0001',
        '+380 (50) 123-45-67', '050 123 45 67', '0501234567', '123-45-67', '+44 20 7946 0018'
      ].each { |number| expect(scrub("call #{number} today")).to eq('call [number removed] today') }
    end

    it 'removes a phone number written with dashes of any length and spaces of any width' do
      [
        "050\u2013123\u201345\u201367", "050 \u2014 123 \u2014 45 \u2014 67", "+380\u202F50\u202F123\u202F45\u202F67",
        "+380\u200950\u2009123\u200945\u200967", "+380\u00A050\u00A0123\u00A045\u00A067", "(050)\u2012123\u2212\u20114567"
      ].each { |number| expect(scrub("call #{number} today")).to eq('call [number removed] today') }
    end

    it 'removes a number that is not a date of this century or the last, or whose hour is not an hour' do
      ['5-12-3456', '1-23-4567', '3456-12-01', '1-23-45 67', '07.11.26 31'].each do |number|
        expect(scrub("call #{number}")).to eq('call [number removed]')
      end
    end

    it 'keeps a date written with any dash, and with an hour after it' do
      text = "on 07\u201311\u20132026, 2026\u201311\u201307 14:03, 07.11.26 14:03, 1999-12-31"

      expect(scrub(text)).to eq(text)
    end

    it 'removes a number of the call even when it is written like a date' do
      expect(described_class.scrub('call back on 12.05.2026', ['2052026'])).to eq('call back on [number removed]')
      expect(described_class.scrub('call back on 12.05.2026', ['1234567'])).to eq('call back on 12.05.2026')
    end

    it 'removes an email address' do
      expect(scrub('write to anna.k+shop@mail.example.com.')).to eq('write to [email removed].')
    end

    it 'removes a link however it is written, and keeps the punctuation after it' do
      {
        'Call card (transcript and recording): https://builder.example.com/?call=c-17' => 'Call card (transcript and recording): [link removed]',
        'listen at http://rec.example.com/c-17.mp3.' => 'listen at [link removed].',
        '(see www.example.com/calls)' => '(see [link removed])',
        'open builder.example.com/?call=c-17 now' => 'open [link removed] now',
        'see <https://example.com|this>' => 'see <[link removed]',
        'https://example.com/?to=anna@example.com' => '[link removed]'
      }.each { |text, scrubbed| expect(scrub(text)).to eq(scrubbed) }
    end

    it 'keeps a bare domain, such as the name of a site' do
      expect(scrub('Website voice call · inclamo.com')).to eq('Website voice call · inclamo.com')
    end

    it 'keeps short numbers, dates and times' do
      text = 'order 1042 of 2026-11-07, paid 07.11.2026 14:03, 12/11/2026, 3 min 12 s, 2 parts, code 123456'

      expect(scrub(text)).to eq(text)
    end

    it 'removes a run of digits that only looks like a date' do
      expect(scrub('12-34-5678')).to eq('[number removed]')
    end

    it 'does not join numbers across a line break or a comma' do
      expect(scrub("order 1042\n2026 arrived, 1043, 1044")).to eq("order 1042\n2026 arrived, 1043, 1044")
    end
  end

  describe 'durations' do
    it 'shows two units at most, as the call card does' do
      expect([0, 45, 60, 192, 3_600, 3_725, 90_061].map { |seconds| described_class.duration(seconds) })
        .to eq(['0 s', '45 s', '1 min', '3 min 12 s', '1 h', '1 h 2 min', '1 d 1 h'])
    end

    it 'shows nothing for a duration that is not a number' do
      expect([nil, '', 'long', -1].map { |value| described_class.duration(value) }).to all(be_nil)
    end
  end

  describe 'the setting' do
    it 'names accounts by id, separated by commas' do
      account = create(:account)

      with_modified_env(INCLAMO_CALL_SLACK_ACCOUNTS: " 1, #{account.id} ") { expect(described_class.enabled?(account)).to be(true) }
      with_modified_env(INCLAMO_CALL_SLACK_ACCOUNTS: "#{account.id}0") { expect(described_class.enabled?(account)).to be(false) }
      with_modified_env(INCLAMO_CALL_SLACK_ACCOUNTS: nil) { expect(described_class.enabled?(account)).to be(false) }
    end
  end

  describe 'the Slack client' do
    it 'stops waiting for Slack before the job\'s lock on the conversation\'s Slack messages runs out' do
      client = nil
      allow(Slack::Web::Client).to receive(:new).and_wrap_original do |original, **options|
        client = original.call(**options)
      end
      allow(described_class).to receive(:text).and_return('A call')
      stub_request(:post, 'https://slack.com/api/chat.postMessage')
        .to_return(status: 200, body: { ok: true, ts: '1765600000.000100' }.to_json, headers: { 'Content-Type' => 'application/json' })
      hook = instance_double(Integrations::Hook, reference_id: 'C0SUPPORT', access_token: 'test')

      described_class.deliver(hook, instance_double(Conversation), nil)

      expect(client).to have_attributes(open_timeout: 5, timeout: 10)
    end
  end

  describe 'the text' do
    let(:account) { create(:account) }
    let(:bot) { create(:agent_bot, account: account) }
    let(:inbox) { create(:channel_api, account: account, webhook_url: nil).inbox.tap { |phone| phone.update!(name: 'Phone') } }
    let(:contact) { create(:contact, account: account, name: 'Anna') }
    let(:attributes) { { 'inclamo_call_entry' => 'outbound', 'inclamo_call_duration' => 75, 'inclamo_call_outcome' => 'callback' } }
    let(:conversation) { create(:conversation, account: account, inbox: inbox, contact: contact, custom_attributes: attributes) }
    # The call's key, as a filing that made the contact leaves it.
    let!(:key) do
      Inclamo::CallConversation.create!(account_id: account.id, call_id: 'c-17', conversation_id: conversation.id, contact_id: contact.id,
                                        matched_by: 'created', created_at: Time.current)
    end

    def record(content)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, private: true,
                       sender: bot, content: content)
    end

    def text
      with_modified_env(FRONTEND_URL: 'https://desk.example.com/') { described_class.text(conversation) }
    end

    it 'escapes what the call carries, so it cannot mention a channel or make a link' do
      contact.update!(name: 'Ann <!here>')
      record('<!channel> see <https://example.com|this> & that <#C0SUPPORT>')

      expect(text).to include('Name: Ann &lt;!here&gt;')
      expect(text).to include('&lt;!channel&gt; see &lt;[link removed] &amp; that &lt;#C0SUPPORT&gt;')
      expect(text).not_to include('<!')
      expect(text).not_to include('https://example.com')
    end

    it 'posts the record without the link to the call\'s transcript and recording' do
      record("Website voice call · inclamo.com\n\nSummary: a demo was booked.\n\n" \
             'Call card (transcript and recording): https://builder.example.com/?call=c-17')

      expect(text).to include("Summary: a demo was booked.\n\nCall card (transcript and recording): [link removed]")
      expect(text).not_to include('builder.example.com')
    end

    it 'takes the first private note of the AI agent as the record, not a note of the team' do
      record('Callback requested. Summary: the caller wants a callback.')
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :outgoing, private: true,
                       sender: create(:user, account: account), content: 'A note of the team')

      expect(text).to include('Summary: the caller wants a callback.')
      expect(text).not_to include('A note of the team')
    end

    it 'cuts a long record' do
      record('a' * 5_000)

      summary = text.split("\n")[3]
      expect(summary.length).to eq(described_class::SUMMARY_LIMIT)
      expect(summary).to end_with('…')
    end

    it 'shows an outcome it has no words for as it is' do
      conversation.update!(custom_attributes: attributes.merge('inclamo_call_outcome' => 'voicemail_left'))
      record('Voicemail left.')

      expect(text.lines.first).to eq("*Call the agent made* · Phone · 1 min 15 s · voicemail_left\n")
    end

    it 'leaves out a name that is a number, an email address or the name of a caller who gave none' do
      record('Resolved.')

      ['+380 50 123 45 67', 'anna@example.com', 'Unknown caller', 'Website visitor'].each do |name|
        contact.update_columns(name: name) # rubocop:disable Rails/SkipsModelValidations
        expect(described_class.text(conversation.reload)).not_to include('Name:')
      end
    end

    it 'shows the name of a contact the filing made, and not the name of a contact it found by number or email' do
      record('Resolved.')

      %w[created anonymous ambiguous].each do |found_by|
        key.update!(matched_by: found_by)
        expect(described_class.text(conversation)).to include('Name: Anna')
      end
      %w[phone email].each do |found_by|
        key.update!(matched_by: found_by)
        expect(described_class.text(conversation)).not_to include('Name:')
      end
    end

    it 'takes the caller\'s number and the shop\'s line from the call, to remove them however they are written' do
      conversation.update!(custom_attributes: attributes.merge('inclamo_call_caller' => '+15512052026', 'inclamo_call_line' => '+15550100100'))
      record('Callback on 12.05.2026, the line 0100100 rang twice.')

      expect(described_class.known_numbers(conversation)).to eq(%w[2052026 0100100])
      expect(text).to include('Callback on [number removed], the line [number removed] rang twice.')
    end

    it 'removes a number from a name' do
      contact.update!(name: 'Anna 0501234567')
      record('Resolved.')

      expect(text).to include('Name: Anna [number removed]')
    end

    it 'links to the conversation, or names it without the helpdesk\'s address' do
      record('Resolved.')

      expect(text).to end_with("<https://desk.example.com/app/accounts/#{account.id}/conversations/#{conversation.display_id}|Open the conversation>")
      with_modified_env(FRONTEND_URL: nil) do
        expect(described_class.text(conversation)).to end_with("Conversation #{conversation.display_id} in the helpdesk")
      end
    end
  end
end
