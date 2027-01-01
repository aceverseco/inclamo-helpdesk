# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# A reply before it leaves for a marketplace. Every person, number and file is
# made up.
RSpec.describe Inclamo::Marketplaces::Outgoing do
  include_context 'with the test marketplace'

  let(:account) { create(:account) }
  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, account: account, platform: 'test') }
  let(:conversation) { create(:conversation, account: account, inbox: shop.inbox) }
  let(:person) { create(:user, account: account, role: :administrator) }
  let(:bot) { create(:agent_bot, account: account) }
  let(:rules) { {} }
  let(:png) { "\x89PNG\r\n\x1A\n\0\0\0\rIHDR".b }

  before { allow(test_market).to receive(:rules).and_return(given_rules(**rules)) }

  # A platform that allows everything, but for what an example names.
  def given_rules(**given)
    Inclamo::Marketplaces::Rules.new(text_limit: 100, split: true, links: true, contacts: true, forbidden: [], replacements: {},
                                     file_types: %w[image/jpeg image/png application/pdf], file_size: 1.kilobyte, files_per_reply: 3,
                                     automatic_texts: [:greeting], **given)
  end

  def reply(content, sender: person, type: :outgoing, files: [], **)
    message = build(:message, account: account, inbox: shop.inbox, conversation: conversation, message_type: type, content: content,
                              sender: sender, **)
    files.each do |name, bytes|
      attachment = message.attachments.new(account_id: account.id, file_type: :file)
      attachment.file.attach(io: StringIO.new(bytes), filename: name, content_type: 'image/png')
    end
    message.tap(&:save!)
  end

  def prepared(message, adapter_class = test_market)
    described_class.prepare(Message.find(message.id), adapter_class)
  end

  # [code, details without the platform's name] of the refusal.
  def refusal(message)
    prepared(message)
    :prepared
  rescue Inclamo::Marketplaces::NotSent => e
    expect(e.details[:platform]).to eq('Test Market')
    [e.code, e.details.except(:platform)]
  end

  describe "a person's reply" do
    let(:rules) { { links: false, contacts: false, forbidden: ['<'], replacements: { '<' => ' less ' } } }

    it 'keeps its words, without the marks the composer writes them with' do
      expect(prepared(reply("Hello! It is **ready**, 2*3 pieces ^_^\\\nSee you ^_^")).text).to eq("Hello! It is ready, 2*3 pieces ^_^\nSee you ^_^")
    end

    {
      'a link' => ['See https://example.com/lamp now', 'https://example.com/lamp'],
      'a phone' => ['Call +1 500 555 0123 now', '+1 500 555 0123'],
      'an email' => ['Write to shop@example.com now', 'shop@example.com'],
      'a forbidden sign' => ['Width < 5', '<']
    }.each do |what, (text, fragment)|
      it "does not leave with #{what}, and names it" do
        expect(refusal(reply(text))).to eq([:not_allowed, { fragment: fragment }])
      end
    end

    it 'does not leave without a word or a file' do
      expect(refusal(reply("\u00A0 "))).to eq([:empty, {}])
    end

    it 'leaves whole on a platform that takes all of it' do
      text = 'See https://example.com/lamp or call +1 500 555 0123, width < 5'

      expect(prepared(reply(text), Inclamo::Marketplaces::Adapters::Prom).text).to eq(text)
    end
  end

  describe 'a text longer than one message' do
    it 'goes on whole where the platform takes several' do
      expect(prepared(reply('word ' * 40)).text.length).to eq(199)
    end

    it 'does not leave where the platform takes one, whoever wrote it' do
      allow(test_market).to receive(:rules).and_return(given_rules(split: false))

      expect(prepared(reply('x' * 100)).text.length).to eq(100)
      [person, bot].each { |sender| expect(refusal(reply('x' * 101, sender: sender))).to eq([:too_long, { limit: 100 }]) }
    end
  end

  describe "the AI agent's reply" do
    let(:rules) { { links: false, contacts: false, forbidden: ['<'], replacements: { '<' => ' less than ' } } }

    it 'is made plain and loses what the platform does not allow' do
      text = "# Your order\n\n**Ready**, see [the page](https://example.com/lamp) or call +1 500 555 0123. Width < 5"

      expect(prepared(reply(text, sender: bot)).text).to eq("Your order\n\nReady, see the page or call. Width less than 5")
    end

    it 'does not leave when nothing is left of it, a file along with it included' do
      expect(refusal(reply('https://example.com', sender: bot))).to eq([:empty, {}])
      expect(refusal(reply('https://example.com', sender: bot, files: { 'lamp.png' => png }))).to eq([:empty, {}])
    end

    it 'does not leave with something that cannot be taken out' do
      allow(Inclamo::Marketplaces::Text).to receive(:plain) { |text, _rules| text }

      expect(refusal(reply('Width < 5', sender: bot))).to eq([:not_allowed, { fragment: '<' }])
    end
  end

  describe 'whose text it is' do
    def author(message)
      described_class.author(message)
    end

    # What Chatwoot has made last in the conversation, bold text in it.
    def made
      yield
      conversation.messages.reload.reorder(:id).last
    end

    it "is a person's when somebody of the team wrote it or ran a macro" do
      macro = create(:macro, account: account, created_by: person, updated_by: person,
                             actions: [{ action_name: 'send_message', action_params: ['See https://example.com'] }])
      sent = made { Macros::ExecutionService.new(macro, conversation, person).perform }

      expect([reply('Hello'), sent].map { |message| author(message) }).to eq(%i[person person])
      allow(test_market).to receive(:rules).and_return(given_rules(links: false))
      expect(refusal(sent)).to eq([:not_allowed, { fragment: 'https://example.com' }])
    end

    it "is a person's when it comes from Slack, also from somebody who is no user here" do
      message = reply('Hello, see https://example.com', sender: nil, external_source_id_slack: '1700000000.000100')

      expect(author(message)).to eq(:person)
      allow(test_market).to receive(:rules).and_return(given_rules(links: false))
      expect(refusal(message)).to eq([:not_allowed, { fragment: 'https://example.com' }])
    end

    it "is the AI agent's when a bot wrote it, through Chatwoot's call or ours" do
      conversation.update!(status: :pending)
      ours = Inclamo::Ai::ProtectedReply.new(conversation: conversation, bot: bot, content: '**Hello**').perform
      builders = Messages::MessageBuilder.new(bot, conversation, { content: '**Hello**' }).perform

      expect([ours, builders].map { |message| author(message) }).to eq(%i[ai ai])
      expect([ours, builders].map { |message| prepared(message).text }).to eq(%w[Hello Hello])
    end

    it 'is automatic when a rule sent it, and it is made plain' do
      rule = create(:automation_rule, account: account, actions: [{ action_name: 'send_message', action_params: ['**Hello**'] }])
      sent = made { AutomationRules::ActionService.new(rule, account, conversation).perform }

      expect(author(sent)).to eq(:automatic)
      expect(prepared(sent).text).to eq('Hello')
    end

    it "is automatic when it is Chatwoot's own text, and it is made plain" do
      shop.inbox.update!(greeting_enabled: true, greeting_message: '**Hello**, see https://example.com')
      allow(test_market).to receive(:rules).and_return(given_rules(links: false))
      sent = made { MessageTemplates::Template::Greeting.new(conversation: conversation).perform }

      expect(author(sent)).to eq(:automatic)
      expect(prepared(sent).text).to eq('Hello, see')
    end

    it "does not let Chatwoot's own text leave where the platform takes none, whoever made it" do
      allow(test_market).to receive(:rules).and_return(given_rules(automatic_texts: []))

      expect(refusal(reply('Hello', type: :template, sender: nil))).to eq([:automatic_text, {}])
    end
  end

  it 'does not let a form or a survey leave: the platform has nothing to show it with' do
    form = reply('Choose', content_type: :input_select, content_attributes: { items: [{ title: 'One', value: '1' }] })
    survey = reply('How was it?', content_type: :input_csat, type: :template, sender: nil)

    expect([form, survey].map { |message| refusal(message) }).to all(eq([:unsupported, {}]))
  end

  describe 'files' do
    it 'are values with the name, the size, the content, and the type their bytes have, in the order they were added' do
      files = prepared(reply('Two files', files: { 'lamp.png' => png, 'manual.png' => '%PDF-1.4 the manual' })).files

      expect(files.map(&:name)).to eq(%w[lamp.png manual.png])
      expect(files.map(&:content_type)).to eq(%w[image/png application/pdf])
      expect(files.map(&:size)).to eq([png.bytesize, 19])
      expect(files.map { |file| file.open(&:read) }).to eq([png, '%PDF-1.4 the manual'])
    end

    it 'leave without a text, unless the platform takes them only along with one' do
      message = reply(nil, files: { 'lamp.png' => png })
      expect(prepared(message)).to have_attributes(text: '', files: contain_exactly(have_attributes(name: 'lamp.png')))

      allow(test_market).to receive(:rules).and_return(given_rules(files_need_text: true))
      expect(refusal(message)).to eq([:text_required, {}])
      expect(prepared(reply('A lamp', files: { 'lamp.png' => png })).files.size).to eq(1)
    end

    it 'of another type are refused by name, whatever they are called, and the good one stays here too' do
      limits = { types: %w[image/jpeg image/png application/pdf], size: 1.kilobyte }

      expect(refusal(reply('Two', files: { 'lamp.png' => png, 'notes.png' => 'only words' }))).to eq([:file_type, { name: 'notes.png', **limits }])
      expect(refusal(reply('Two', files: { 'lamp.png' => png, 'empty.png' => '' }))).to eq([:file_type, { name: 'empty.png', **limits }])
    end

    it 'too large are refused by name' do
      expect(prepared(reply('One', files: { 'lamp.png' => png.ljust(1.kilobyte, "\0") })).files.size).to eq(1)
      expect(refusal(reply('One', files: { 'large.png' => png.ljust(1.kilobyte + 1, "\0") }))).to match([:file_too_large, include(name: 'large.png')])
    end

    it 'too many are refused by their number' do
      expect(refusal(reply('Four', files: { '1.png' => png, '2.png' => png, '3.png' => png, '4.png' => png }))).to eq([:too_many_files, { limit: 3 }])
    end

    it 'are refused where the platform takes none' do
      [{ file_types: [] }, { files_per_reply: 0 }].each do |none|
        allow(test_market).to receive(:rules).and_return(given_rules(**none))
        expect(refusal(reply('One', files: { 'lamp.png' => png }))).to eq([:files_not_taken, {}])
      end
    end

    it 'that are gone from the storage hold the reply back' do
      message = reply('One', files: { 'lamp.png' => png })
      blob = message.attachments.sole.file.blob
      blob.service.delete(blob.key)

      expect(refusal(message)).to eq([:file_missing, {}])
    end

    it 'have an address that opens without a sign-in for a day, made only when it is asked for' do
      allow(Inclamo::Marketplaces::FileAddress).to receive(:of).and_call_original
      file = prepared(reply('One', files: { 'lamp.png' => png })).files.sole
      expect(Inclamo::Marketplaces::FileAddress).not_to have_received(:of)

      signed = file.url[%r{\Ahttps?://[^/]+/rails/active_storage/blobs/proxy/([^/]+)/lamp\.png\z}, 1]

      expect(ActiveStorage::Blob.find_signed(signed)&.filename.to_s).to eq('lamp.png')
      travel(23.hours + 59.minutes) { expect(ActiveStorage::Blob.find_signed(signed)).to be_present }
      travel(24.hours + 1.minute) { expect(ActiveStorage::Blob.find_signed(signed)).to be_nil }
    end
  end

  it 'prints nothing of what is said, of a file or of its address' do
    ready = prepared(reply('A secret word', files: { 'passport.png' => png }))
    unit = Inclamo::Marketplaces::Values::Unit.new(kind: :text_with_files, text: ready.text, files: ready.files)

    printed = [ready, ready.files.sole, unit].flat_map { |value| [value.inspect, value.to_s] }.join

    expect(printed).not_to match(/secret|passport|active_storage/)
    expect(printed).to include('image/png')
  end
end
