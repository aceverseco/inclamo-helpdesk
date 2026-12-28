# frozen_string_literal: true

require 'rails_helper'

# Chatwoot's own ways of adding a user to an account (Api::V1::Accounts::
# AgentsController: one invitation, and the bulk invitation of onboarding)
# under the limit the store app gave the account (Inclamo::UserLimit).
RSpec.describe 'Inviting users under the account\'s user limit', type: :request do
  let(:account) { create(:account, limits: { 'agents' => 5 }) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:plan_text) { I18n.t('inclamo.user_limit.reached_plan', count: 5, locale: :en) }

  def invite(email)
    post "/api/v1/accounts/#{account.id}/agents", params: { email: email, name: 'New Person', role: 'agent' },
                                                  headers: admin.create_new_auth_token, as: :json
    response
  end

  def invite_many(emails)
    post "/api/v1/accounts/#{account.id}/agents/bulk_create", params: { emails: emails }, headers: admin.create_new_auth_token, as: :json
    response
  end

  def add_agents(count)
    count.times { create(:user, account: account, role: :agent) }
  end

  it 'lets in the fifth user and refuses the sixth with the plan\'s text' do
    add_agents(3)

    expect { invite('fifth@example.test') }.to change(AccountUser, :count).by(1)
    expect(response).to have_http_status(:success)

    expect { invite('sixth@example.test') }.not_to change(AccountUser, :count)
    expect(response).to have_http_status(:payment_required)
    expect(response.parsed_body['error']).to eq(plan_text)
    expect(response.parsed_body['error']).not_to include('purchase more licenses')
    expect(User.from_email('sixth@example.test')).to be_nil
  end

  it 'counts administrators and invited agents alike' do
    create(:user, account: account, role: :administrator)
    add_agents(3)

    invite('sixth@example.test')
    expect(response).to have_http_status(:payment_required)
    expect(account.account_users.count).to eq(5)
  end

  it 'does not count the agent bots' do
    add_agents(3)
    inbox = create(:inbox, account: account)
    3.times { AgentBotInbox.create!(inbox: inbox, agent_bot: create(:agent_bot, account: account), account: account) }

    invite('fifth@example.test')
    expect(response).to have_http_status(:success)
    expect(account.account_users.count).to eq(5)
  end

  it 'removes nobody from an account that already has more users, and lets no one else in' do
    add_agents(6)

    expect { invite('eighth@example.test') }.not_to change(AccountUser, :count)
    expect(response).to have_http_status(:payment_required)
    expect(account.account_users.count).to eq(7)
  end

  it 'refuses a bulk invitation that would pass the limit, and adds nobody from it' do
    add_agents(2)

    expect { invite_many(%w[a@example.test b@example.test c@example.test]) }.not_to change(AccountUser, :count)
    expect(response).to have_http_status(:payment_required)
    expect(response.parsed_body['error']).to eq(plan_text)

    expect { invite_many(%w[a@example.test b@example.test]) }.to change(AccountUser, :count).by(2)
    expect(response).to have_http_status(:success)
  end

  it 'tells the limit in the account\'s language' do
    account.update!(locale: 'uk')
    add_agents(4)

    invite('sixth@example.test')
    expect(response).to have_http_status(:payment_required)
    expect(response.parsed_body['error']).to eq(I18n.t('inclamo.user_limit.reached_plan', count: 5, locale: :uk))
    expect(response.parsed_body['error']).to include('Inclamo')
  end

  context 'with an account the store app gave no limit' do
    let(:account) { create(:account) }

    it 'adds users as before' do
      add_agents(6)

      expect { invite('eighth@example.test') }.to change(AccountUser, :count).by(1)
      expect(response).to have_http_status(:success)
      expect(account.usage_limits[:agents]).to eq(ChatwootApp.max_limit)
    end
  end

  # An account that belongs to a website has no store, so nobody there can
  # choose a plan in a Shopify admin.
  context 'with an account that belongs to a website' do
    let(:account) do
      Inclamo::Provisioning::WebsiteAccountForProvedEmail.new(email: 'owner@example.test', website_url: 'https://example.com', language: language,
                                                              made_via: 'operator').call.account
    end
    let(:admin) { account.administrators.sole }
    let(:language) { 'en' }
    # The approved words for such an account, by language; none when nil.
    let(:words) { nil }

    # Whatever the locale files hold, the examples have the words they name.
    # The texts are frozen, so each language's are replaced and put back.
    around do |example|
      languages = I18n.backend.translations(do_init: true).slice(:en, :uk)
      kept = languages.transform_values { |texts| texts[:inclamo] }
      languages.each do |code, texts|
        limit = texts[:inclamo][:user_limit].except(:reached_website)
        limit = limit.merge(reached_website: words.fetch(code)) if words
        texts[:inclamo] = texts[:inclamo].merge(user_limit: limit)
      end
      example.run
    ensure
      languages.each { |code, texts| texts[:inclamo] = kept.fetch(code) }
    end

    # Adds four more users, and answers what the fifth invitation is told.
    def refusal
      %w[a b c d].each do |name|
        invite("#{name}@example.test")
        expect(response).to have_http_status(:success)
      end
      expect { invite('e@example.test') }.not_to change(AccountUser, :count)
      expect(response).to have_http_status(:payment_required)
      expect(account.account_users.count).to eq(5)
      response.parsed_body['error']
    end

    %w[en uk].each do |code|
      context "when its language is #{code}" do
        let(:language) { code }

        it 'lets in four more, and refuses the next with the text without a plan while its own words are not approved' do
          expect(refusal).to eq(I18n.t('inclamo.user_limit.reached', locale: code))
          expect(response.body).not_to match(/shopify|translation missing/i)
        end
      end
    end

    context 'with approved words' do
      let(:words) do
        # rubocop:disable Style/FormatStringToken
        { en: { one: 'en one %{count}', other: 'en other %{count}' },
          uk: { one: 'uk one %{count}', few: 'uk few %{count}', many: 'uk many %{count}', other: 'uk other %{count}' } }
        # rubocop:enable Style/FormatStringToken
      end

      it 'refuses with them and the limit, one by one and many at once' do
        expect(refusal).to eq('en other 5')

        invite_many(%w[f@example.test g@example.test])
        expect(response).to have_http_status(:payment_required)
        expect(response.parsed_body['error']).to eq('en other 5')
      end

      it 'refuses in the account\'s language' do
        account.update!(locale: 'uk')

        expect(refusal).to eq('uk many 5')
      end
    end

    it 'does not change what a store\'s account is told' do
      store = create(:account, limits: { 'agents' => 5 })

      expect(Inclamo::UserLimit.refusal_text(store)).to eq(plan_text)
      expect(Inclamo::UserLimit.refusal_text(account)).to eq(I18n.t('inclamo.user_limit.reached'))
    end
  end

  it 'answers the installation\'s refusal without a plan when the account has no limit of its own' do
    expect(Inclamo::UserLimit.refusal_text(create(:account))).to eq(I18n.t('inclamo.user_limit.reached'))
    expect(Inclamo::UserLimit.refusal_text(nil)).to eq(I18n.t('inclamo.user_limit.reached'))
    expect(Inclamo::UserLimit.refusal_text(account)).to eq(plan_text)
  end

  it 'reads only a whole positive number as the account\'s limit' do
    expect(Inclamo::UserLimit.of(account)).to eq(5)
    [{ 'agents' => '5' }, { 'agents' => 0 }, { 'agents' => nil }, {}].each do |limits|
      account.update!(limits: limits)
      expect(Inclamo::UserLimit.of(account)).to be_nil
      expect(account.usage_limits[:agents]).to eq(ChatwootApp.max_limit)
    end
  end
end
