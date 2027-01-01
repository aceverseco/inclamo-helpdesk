# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# What the helpdesk sends by itself, in the inbox of a marketplace's shop, of a
# TikTok Shop shop and in a plain API inbox.
RSpec.describe Inclamo::ExternalChannels::AutomaticTexts do
  include_context 'with the test marketplace'

  let(:account) { create(:account, auto_resolve_after: 60, auto_resolve_message: 'Nobody wrote for a while.') }
  let(:everything) { %i[greeting out_of_office auto_resolve] }

  def shop(platform = 'test')
    create(:inclamo_marketplace_connection, :with_inbox, account: account, platform: platform).inbox
  end

  def allow_texts(*texts)
    allow(test_market).to receive(:rules).and_return(test_market.rules.with(automatic_texts: texts))
  end

  # The other inboxes: nothing is held back there.
  def others
    [create(:inclamo_tiktok_shop_connection, :with_inbox, account: account).inbox, create(:channel_api, account: account).inbox]
  end

  def conversation_in(inbox, **)
    create(:conversation, account: account, inbox: inbox, **)
  end

  def automatic(conversation)
    conversation.messages.template.map(&:content)
  end

  describe 'the greeting' do
    def greeted(inbox)
      inbox.update!(greeting_enabled: true, greeting_message: 'Welcome!')
      conversation = conversation_in(inbox)
      2.times { create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Hello') }
      automatic(conversation)
    end

    it "is made once where the platform's rules name it, and not at all where they do not" do
      allow_texts(:greeting)
      expect(greeted(shop)).to eq(['Welcome!'])

      allow_texts(:out_of_office, :auto_resolve)
      expect(greeted(shop)).to be_empty
    end

    it 'is as before on Prom, on TikTok Shop and in a plain API inbox' do
      expect([shop('prom'), *others].map { |inbox| greeted(inbox) }).to all(eq(['Welcome!']))
    end
  end

  describe 'the out-of-office text' do
    # Closed on every day of the week.
    def told_at_night(inbox)
      inbox.update!(working_hours_enabled: true, out_of_office_message: 'We are closed.')
      inbox.working_hours.each { |hours| hours.update!(closed_all_day: true, open_all_day: false) }
      conversation = conversation_in(inbox)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Hello')
      automatic(conversation)
    end

    it "is made where the platform's rules name it, and not at all where they do not" do
      allow_texts(:out_of_office)
      expect(told_at_night(shop)).to eq(['We are closed.'])

      allow_texts(:greeting, :auto_resolve)
      expect(told_at_night(shop)).to be_empty
    end

    it 'is as before on Prom, on TikTok Shop and in a plain API inbox' do
      expect([shop('prom'), *others].map { |inbox| told_at_night(inbox) }).to all(eq(['We are closed.']))
    end
  end

  describe 'the text at automatic resolution' do
    # Every conversation in turn, as the job does with those nobody wrote in.
    def resolved(inbox)
      conversation = conversation_in(inbox, status: :open)
      create(:message, account: account, inbox: inbox, conversation: conversation, message_type: :incoming, content: 'Hello')
      conversation.update!(last_activity_at: 2.hours.ago)
      Conversations::ResolutionJob.perform_now(account: account)
      expect(conversation.reload).to be_resolved
      expect(conversation.messages.where(status: :failed)).to be_empty
      automatic(conversation)
    end

    it "is made where the platform's rules name it; the conversation is resolved either way" do
      allow_texts(:auto_resolve)
      expect(resolved(shop)).to eq(['Nobody wrote for a while.'])

      allow_texts(:greeting, :out_of_office)
      expect(resolved(shop)).to be_empty
    end

    it 'is as before on Prom, on TikTok Shop and in a plain API inbox' do
      expect([shop('prom'), *others].map { |inbox| resolved(inbox) }).to all(eq(['Nobody wrote for a while.']))
    end
  end

  describe 'the satisfaction survey' do
    def asked(inbox)
      inbox.update!(csat_survey_enabled: true)
      conversation = conversation_in(inbox, status: :resolved)
      CsatSurveyService.new(conversation: conversation).perform
      conversation.messages.where(content_type: :input_csat).count
    end

    it 'is never made in the inbox of a marketplace, whatever its rules allow' do
      allow_texts(*everything)
      surveys = Inclamo::Marketplaces.keys.index_with { |platform| asked(shop(platform)) }
      expect(surveys).to include('prom', 'test')
      expect(surveys.values).to all(eq(0))
      expect(Message.where(account: account)).to be_empty
    end

    it 'is not made for a shop disconnected before either' do
      connection = create(:inclamo_marketplace_connection, :with_inbox, account: account)
      connection.disconnect!

      expect(asked(connection.inbox)).to eq(0)
    end

    it 'is as before on TikTok Shop and in a plain API inbox' do
      expect(others.map { |inbox| asked(inbox) }).to eq([1, 1])
    end
  end
end
