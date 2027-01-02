# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/provisioning_requests')
require Rails.root.join('custom/spec/support/ai_service_stubs')

# Capability default-website-widget: what the website inbox of a new hosted
# account starts with, and whose it is afterwards.
RSpec.describe 'The website inbox of a new hosted account', type: :request do
  include_context 'with app provisioning'
  include AiServiceStubs

  # Words of these specs, in the shape of custom/config/website_inbox_texts.yml.
  let(:words) do
    %w[en uk].index_with do |language|
      {
        'title' => "Heading #{language}", 'tagline' => "Line #{language}",
        'store' => %w[one two three].map { |name| { 'label' => "Store #{name} #{language}", 'message' => "Message of store #{name} #{language}" } },
        'no_store' => %w[one two].map { |name| { 'label' => "Site #{name} #{language}", 'message' => "Message of site #{name} #{language}" } }
      }
    end
  end
  let(:approved) { words }
  let(:administrator) { User.from_email('alex@example.test') }

  before { stub_const('Inclamo::Provisioning::WebsiteInboxTexts::TEXTS', approved) }

  def saved_settings(inbox)
    Inclamo::WebsiteWidget.find_by!(inbox_id: inbox.id).settings
  end

  def starters(*entries)
    entries.each.with_index(1).map { |(label, message), number| { 'id' => "starter-#{number}", 'label' => label, 'message' => message, 'enabled' => true } }
  end

  # An account of somebody with a website and no store, and its inbox.
  def website_account(locale)
    account = create(:account, name: 'Example Site', locale: locale, custom_attributes: { 'timezone' => 'Europe/Lisbon' })
    create(:user, account: account, role: :administrator)
    [account, Inclamo::Provisioning::WebsiteInbox.create!(account, website_url: 'https://site.example', store: false)]
  end

  def editor_url(inbox)
    "/api/v1/accounts/#{inbox.account_id}/inclamo/website_widgets/#{inbox.id}"
  end

  # What the website widget editor shows the administrator.
  def editor(inbox)
    get editor_url(inbox), headers: administrator.create_new_auth_token
    expect(response).to have_http_status(:ok), response.body
    response.parsed_body
  end

  # Saves in the editor what the block makes of the shown values.
  def save_in_editor(inbox)
    shown = editor(inbox)
    yield shown['settings'], shown['native']
    patch editor_url(inbox), headers: administrator.create_new_auth_token, as: :json,
                             params: { configuration: shown.slice('revision', 'settings', 'native') }
    expect(response).to have_http_status(:ok), response.body
  end

  describe 'the look and voice' do
    it 'has the dark header and voice on, everything else of the widget as the editor starts with it' do
      provision

      inbox = storefront_inbox
      expect(inbox.channel).to have_attributes(widget_color: '#1F2937', pre_chat_form_enabled: false)
      expect(inbox).to have_attributes(portal_id: nil, csat_survey_enabled: false, greeting_enabled: false)
      expect(inbox.avatar).not_to be_attached
      shown = editor(inbox)
      expect(shown['settings']).to eq(Inclamo::WebsiteWidget.defaults('fr').merge('voice' => true))
      expect(shown['settings']).to include('position' => 'right', 'type' => 'standard', 'icon' => 'chat', 'launcher_title' => '', 'offset_x' => 20,
                                           'offset_y' => 20, 'theme' => 'light', 'visibility' => { 'mode' => 'all', 'rules' => [] }, 'links' => [])
      expect(shown['native']).to include('widget_color' => '#1F2937')
    end

    it 'saves only what differs, so the widget follows the account when its language changes' do
      provision
      inbox = storefront_inbox
      expect(saved_settings(inbox)).to eq('voice' => true)

      inbox.account.update!(locale: 'es')

      expect(Inclamo::WebsiteWidget.for_public(inbox.reload)['locale']).to eq('es')
    end

    it 'keeps the reply time, the hours and the conversation settings of a storefront inbox, with and without a store' do
      provision
      _account, of_website = website_account('en')

      [[storefront_inbox, 'America/New_York'], [of_website, 'Europe/Lisbon']].each do |inbox, zone|
        expect(inbox.reload).to have_attributes(working_hours_enabled: true, timezone: zone)
        expect(inbox.channel).to have_attributes(reply_time: 'in_a_day', end_conversation: false)
      end
    end
  end

  describe 'the greeting and the starters' do
    it 'are the words for a store in the account\'s language' do
      { 'en' => 'english', 'uk' => 'ukrainian' }.each do |locale, name|
        provision("#{name}-store.myshopify.com", shop: { locale: locale })

        inbox = storefront_inbox("#{name}-store.myshopify.com")
        expect(inbox.account.locale).to eq(locale)
        expect(inbox.channel).to have_attributes(welcome_title: "Heading #{locale}", welcome_tagline: "Line #{locale}")
        expect(saved_settings(inbox)).to eq(
          'voice' => true,
          'starters' => starters(["Store one #{locale}", "Message of store one #{locale}"], ["Store two #{locale}", "Message of store two #{locale}"],
                                 ["Store three #{locale}", "Message of store three #{locale}"])
        )
        expect(Inclamo::WebsiteWidget.for_public(inbox)['starters'].pluck('label')).to eq(%w[one two three].map { |one| "Store #{one} #{locale}" })
      end
    end

    it 'are the words for a website when the account has no store, and the rest is the same' do
      %w[en uk].each do |locale|
        account, inbox = website_account(locale)

        expect(inbox).to have_attributes(name: 'Example Site', account_id: account.id)
        expect(inbox.members).to match_array(account.administrators)
        expect(inbox.channel).to have_attributes(website_url: 'https://site.example', widget_color: '#1F2937', welcome_title: "Heading #{locale}",
                                                 welcome_tagline: "Line #{locale}")
        expect(saved_settings(inbox)).to eq(
          'voice' => true,
          'starters' => starters(["Site one #{locale}", "Message of site one #{locale}"], ["Site two #{locale}", "Message of site two #{locale}"])
        )
      end
    end

    it 'are none in a language without words, with a store and without, and the log says so' do
      allow(Rails.logger).to receive(:info).and_call_original
      provision(shop: { locale: 'de' })
      _account, of_website = website_account('de')

      [storefront_inbox, of_website].each do |inbox|
        expect(inbox.account.locale).to eq('de')
        expect(inbox.channel).to have_attributes(widget_color: '#1F2937', welcome_title: nil, welcome_tagline: nil)
        expect(saved_settings(inbox)).to eq('voice' => true)
        expect(Inclamo::WebsiteWidget.for_public(inbox)['starters']).to eq([])
        expect(Rails.logger).to have_received(:info).with("[inclamo] website inbox #{inbox.id} of account #{inbox.account_id} starts " \
                                                          'without a greeting and starters: no texts in de').once
      end
    end

    it 'do not take a language for a near one' do
      stub_const('Inclamo::Provisioning::WebsiteInboxTexts::TEXTS', { 'pt' => words['en'] })

      provision(shop: { locale: 'pt-BR' })

      expect(storefront_inbox.account.locale).to eq('pt_BR')
      expect(storefront_inbox.channel.welcome_title).to be_nil
    end
  end

  # The file as it is in the repository: a word it holds must not stop an
  # account from being made.
  describe 'an account in each language of the approved words' do
    let(:approved) { YAML.safe_load(Rails.root.join('custom/config/website_inbox_texts.yml').read) }

    # The heading, the line under it and each button with what it sends.
    def words_of(inbox)
      [inbox.channel.welcome_title, inbox.channel.welcome_tagline, *Inclamo::WebsiteWidget.for_public(inbox)['starters'].pluck('label', 'message')]
    end

    it 'greets in English, and offers what a store\'s shopper or another website\'s visitor may want' do
      provision(shop: { locale: 'en' })
      _account, of_website = website_account('en')

      greeting = ['Hello! What can we help you with?', 'Write your question here and we will answer.']
      expect(words_of(storefront_inbox)).to eq(
        greeting + [['Where is my order?', 'Where is my order?'], ['Returns and exchanges', 'I would like to return or exchange an item.'],
                    ['Question about a product', 'I have a question about a product.']]
      )
      expect(words_of(of_website)).to eq(
        greeting + [['Ask a question', 'I have a question.'], ['Talk to the team', 'I would like to talk to your team.']]
      )
    end

    it 'greets in Ukrainian, and offers the same' do
      provision(shop: { locale: 'uk' })
      _account, of_website = website_account('uk')

      greeting = ['Вітаємо! Чим можемо допомогти?', 'Напишіть своє питання тут, і ми відповімо.']
      expect(words_of(storefront_inbox)).to eq(
        greeting + [['Де моє замовлення?', 'Де моє замовлення?'], ['Повернення та обмін', 'Хочу повернути або обміняти товар.'],
                    ['Питання про товар', 'У мене питання про товар.']]
      )
      expect(words_of(of_website)).to eq(
        greeting + [['Поставити питання', 'У мене є питання.'], ['Поговорити з командою', 'Хочу поговорити з вашою командою.']]
      )
    end

    it 'is made with them, and one in a language without them is made too' do
      without = (Account.locales.keys - approved.keys).first
      (approved.keys + [without]).each_with_index do |locale, index|
        domain = "language-#{index}.myshopify.com"

        provision(domain, shop: { locale: locale })
        expect(response).to have_http_status(:created), "#{locale}: #{response.body}"
        _account, of_website = website_account(locale)

        [storefront_inbox(domain), of_website].each do |inbox|
          expect(inbox.account.locale).to eq(locale)
          expect(inbox.channel).to have_attributes(welcome_title: approved.dig(locale, 'title'), welcome_tagline: approved.dig(locale, 'tagline'))
          expect(Inclamo::WebsiteWidget.for_public(inbox)).to include('position' => 'right')
        end
      end
    end
  end

  describe 'after it is made' do
    let(:inbox) { storefront_inbox }

    before { provision(shop: { locale: 'en' }) }

    it 'is the team\'s: what they change or switch off stays when the app sends its requests again' do
      save_in_editor(inbox) do |settings, native|
        settings['voice'] = false
        settings['starters'].each { |entry| entry['enabled'] = false }
        native.merge!('widget_color' => '#0f766e', 'welcome_title' => '', 'welcome_tagline' => '')
      end
      saved = saved_settings(inbox)
      expect(saved).to include('voice' => false)

      provision(shop: { locale: 'en' })
      expect(response.parsed_body['outcome']).to eq('existed')
      ask_for_chat(with: { storefront_url: 'https://example-store.example' })
      expect(response.parsed_body['outcome']).to eq('existed')

      expect(saved_settings(inbox)).to eq(saved)
      expect(inbox.channel.reload).to have_attributes(widget_color: '#0f766e', welcome_title: '', welcome_tagline: '')
      expect(Inclamo::WebsiteWidget.for_public(inbox)).to include('voice' => false, 'starters' => [])
      expect(editor(inbox)['settings']).to include('voice' => false)
    end

    it 'stays the team\'s when the account is suspended and restored' do
      save_in_editor(inbox) { |settings, _native| settings['voice'] = false }
      remove_app

      provision(shop: { locale: 'en' })

      expect(response.parsed_body['outcome']).to eq('restored')
      expect(saved_settings(inbox)).to include('voice' => false)
    end

    it 'starts anew when the team deleted it and the app asks for another' do
      inbox.destroy!

      ask_for_chat

      expect(response.parsed_body['outcome']).to eq('created')
      expect(storefront_inbox.channel).to have_attributes(widget_color: '#1F2937', welcome_title: 'Heading en')
      expect(saved_settings(storefront_inbox)).to include('voice' => true)
    end
  end

  describe 'the "Talk to us" button' do
    let(:inbox) { storefront_inbox }

    before { provision }

    def button?
      Inclamo::WebsiteWidget.for_public(inbox)['voice']
    end

    it 'waits for the operator\'s list and for an agent that answers in the inbox, and then needs nothing of the team' do
      saved = saved_settings(inbox)
      with_modified_env(INCLAMO_WIDGET_VOICE_ACCOUNTS: '*') do
        expect(button?).to be(false)
        expect(editor(inbox)['voice']).to eq('rollout' => true, 'connected' => false)
      end

      connect_ai_agent(inbox.account, [inbox])

      [nil, '', (inbox.account_id + 1).to_s].each do |list|
        with_modified_env(INCLAMO_WIDGET_VOICE_ACCOUNTS: list) do
          expect(button?).to be(false), list.inspect
          expect(editor(inbox)['voice']).to eq('rollout' => false, 'connected' => true)
        end
      end
      with_modified_env(INCLAMO_WIDGET_VOICE_ACCOUNTS: "#{inbox.account_id + 1},#{inbox.account_id}") do
        expect(button?).to be(true)
        expect(editor(inbox)).to include('voice' => { 'rollout' => true, 'connected' => true }, 'settings' => a_hash_including('voice' => true))
      end
      expect(saved_settings(inbox)).to eq(saved)
    end
  end

  describe 'a website inbox made in the dashboard' do
    it 'starts as before, also in an account that was given one' do
      provision(shop: { locale: 'en' })

      post "/api/v1/accounts/#{provisioned.account_id}/inboxes", headers: administrator.create_new_auth_token, as: :json,
                                                                 params: { name: 'By hand', channel: { type: 'web_widget', website_url: 'https://by-hand.example' } }

      expect(response).to have_http_status(:ok)
      by_hand = provisioned.account.inboxes.find_by!(name: 'By hand')
      expect(by_hand.channel).to have_attributes(widget_color: '#1f93ff', welcome_title: nil, welcome_tagline: nil, reply_time: 'in_a_few_minutes')
      expect(Inclamo::WebsiteWidget.find_by(inbox_id: by_hand.id)).to be_nil
      expect(Inclamo::WebsiteWidget.for_public(by_hand)).to eq({})
      expect(editor(by_hand)['settings']).to eq(Inclamo::WebsiteWidget.defaults('en'))
    end
  end
end
