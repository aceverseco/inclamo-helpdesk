# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')
require Rails.root.join('custom/spec/support/sentry_reports')
require Rails.root.join('custom/spec/support/epicentr_orders')

# The account's shops on marketplaces (capability marketplace-connection), with
# Prom as the platform. Every key, number and name is made up.
RSpec.describe 'Marketplace connections', type: :request do
  let(:account) { create(:account) }
  let!(:admin) { create(:user, account: account, role: :administrator) }
  let(:agent) { create(:user, account: account, role: :agent) }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/marketplaces/connections" }
  let(:key) { 'prom-key-for-specs-7f3a9c' }
  let(:rooms) { 'https://my.prom.ua/api/v1/chat/rooms' }
  let(:shop) { { platform: 'prom', name: 'Example Shop', credentials: { token: key }, credential_expires_on: '2027-03-31' } }

  around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'prom', INCLAMO_E2E: nil) { example.run } }

  # Dialogs of two buyers under the shop's number tell whose key it is.
  def prom_answers(status: 200, shop_number: '500', token: key)
    names = shop_number ? ["11_#{shop_number}_buyer", "12_#{shop_number}_buyer"] : []
    body = { status: 'ok', data: { rooms: names.map { |name| { ident: name } } } }
    stub_request(:get, rooms).with(query: hash_including({}), headers: { 'Authorization' => "Bearer #{token}" })
                             .to_return(status: status, body: body.to_json, headers: { 'Content-Type' => 'application/json' })
  end

  def ask(method, path = '', user: admin, **params)
    public_send(method, "#{base}#{path}", params: params.presence, headers: user.create_new_auth_token, as: :json)
    response.parsed_body
  end

  describe 'who may ask' do
    let!(:connection) { create(:inclamo_marketplace_connection, :with_inbox, account: account) }

    it 'refuses all four calls to a member who is not an administrator, and changes nothing' do
      calls = [[:get, ''], [:post, '', shop], [:put, "/#{connection.id}/credentials", shop], [:delete, "/#{connection.id}"]]
      calls.each do |method, path, params|
        body = ask(method, path, user: agent, **params.to_h)

        expect(response).to have_http_status(:forbidden), method.to_s
        expect(body).to eq('error' => 'forbidden', 'message' => 'Only an administrator can see and change the connected marketplace shops.')
      end
      expect(Inclamo::MarketplaceConnection.all.map { |one| [one.id, one.status] }).to eq([[connection.id, 'connected']])
    end

    it 'finds no shop of another account and does not list one' do
      elsewhere = create(:inclamo_marketplace_connection, :with_inbox)

      ask(:put, "/#{elsewhere.id}/credentials", **shop)
      expect(response).to have_http_status(:not_found)
      ask(:delete, "/#{elsewhere.id}")
      expect(response).to have_http_status(:not_found)
      expect(elsewhere.reload).to be_connected
      expect(ask(:get)['connections'].pluck('id')).to eq([connection.id])
    end

    it 'refuses a stranger' do
      get base, as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'the list' do
    let(:form) do
      [{ 'name' => 'token', 'kind' => 'text', 'secret' => true, 'required' => true },
       { 'name' => 'credential_expires_on', 'kind' => 'date', 'secret' => false, 'required' => false }]
    end
    let(:prom) do
      { 'key' => 'prom', 'title' => 'Prom.ua', 'offered' => true, 'counterpart' => 'buyer', 'oauth' => false, 'credential_fields' => form }
    end

    it 'names the platforms offered with their forms, and no shop yet' do
      expect(ask(:get)).to eq('encryption_configured' => true, 'platforms' => [prom], 'connections' => [])
    end

    it 'shows every shop of the account, the disconnected ones last' do
      gone = create(:inclamo_marketplace_connection, :with_inbox, :disconnected, account: account, name: 'Old Shop')
      stopped = create(:inclamo_marketplace_connection, :with_inbox, :refused, account: account, name: 'Stopped Shop',
                                                                               credential_expires_on: Date.new(2027, 1, 31))

      shown = ask(:get)['connections']

      expect(shown.pluck('id')).to eq([stopped.id, gone.id])
      expect(shown.first).to eq(
        'id' => stopped.id, 'platform' => 'prom', 'country' => nil, 'title' => 'Prom.ua', 'name' => 'Stopped Shop',
        'status' => 'refused', 'problem' => 'key_refused', 'problem_at' => stopped.reload.problem_at.as_json,
        'problem_until' => nil, 'problem_right' => nil, 'problem_dialog' => nil, 'problem_site' => nil, 'sites' => [], 'counterpart' => 'buyer',
        'inbox_id' => stopped.inbox_id, 'inbox_name' => stopped.inbox.name, 'credential_expires_on' => '2027-01-31',
        'key_ends_in_days' => nil, 'connected_at' => stopped.connected_at.as_json, 'disconnected_at' => nil, 'last_success_at' => nil
      )
      expect(shown.last).to include('status' => 'disconnected', 'disconnected_at' => be_present, 'credential_expires_on' => nil)
    end

    # At this moment it is the 29th in Kyiv, and still the 28th in UTC.
    it "counts the last days of a key by the marketplace's calendar, and only of a key that has a day" do
      travel_to(Time.utc(2026, 12, 28, 23, 0))
      %w[monomarket prom].each do |platform|
        create(:inclamo_marketplace_connection, :with_inbox, account: account, platform: platform, credential_expires_on: Date.new(2027, 1, 3))
      end
      create(:inclamo_marketplace_connection, :with_inbox, account: account, credential_expires_on: Date.new(2027, 1, 13))
      create(:inclamo_marketplace_connection, :signed_in, :with_inbox, account: account)

      expect(ask(:get)['connections'].to_h { |one| one.values_at('credential_expires_on', 'platform').then { |key| [key, one['key_ends_in_days']] } })
        .to eq(%w[2027-01-03 monomarket] => 5, %w[2027-01-03 prom] => 5, %w[2027-01-13 prom] => nil, [nil, 'olx'] => nil)
    end

    it 'names the right the key of a connected shop lacks, as its cabinet does and in the language of the account' do
      shop = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account)
      shop.feeds.update_all(problem: 'right_missing')
      shop.note_troubles!
      right = -> { ask(:get)['connections'].sole.values_at('problem', 'problem_right') }

      expect(right.call).to eq(['right_missing', 'Chat: read and write'])
      account.update!(locale: 'uk')
      expect(right.call).to eq(['right_missing', 'Чат: читання та запис'])

      feed = Inclamo::Marketplaces::Values::Feed.new(key: 'prom', seconds: 30)
      allow(Inclamo::Marketplaces::Adapters::Prom).to receive(:feeds).and_return([feed])
      expect(right.call).to eq(['right_missing', nil])
    end

    # Whatever else was wrong with a shop, nobody can know it now.
    it 'says of every connected shop until when its platform takes no requests, and of no other' do
      travel_to(Time.utc(2026, 12, 28, 10, 0, 20))
      %i[with_feeds refused disconnected].each { |trait| create(:inclamo_marketplace_connection, :with_inbox, trait, account: account) }
      other = create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, account: account)
      other.feeds.update_all(problem: 'no_answer')
      other.note_troubles!
      troubles = -> { ask(:get)['connections'].map { |shop| shop.values_at('status', 'problem', 'problem_at', 'problem_until') } }

      blocked = Inclamo::Marketplaces::Error::EgressBlocked.new(retry_after: 1200)
      Inclamo::Marketplaces::Budget.new(Inclamo::Marketplaces::Adapters::Prom, other, :reply).heed(blocked)

      shut_out = ['connected', 'address_blocked', nil, '2026-12-28T10:21:00.000Z']
      expect(troubles.call)
        .to eq([shut_out, ['refused', 'key_refused', Time.current.as_json, nil], shut_out, ['disconnected', nil, nil, nil]])
      travel_to(Time.utc(2026, 12, 28, 10, 20, 20))
      expect(troubles.call.values_at(0, 2))
        .to eq([['connected', nil, nil, nil], ['connected', 'no_answer', '2026-12-28T10:00:20.000Z', nil]])
    end

    it 'says how each site of a connected shop is read, and which one is in trouble' do
      shop = create(:inclamo_marketplace_connection, :with_inbox, account: account)
      since = Time.zone.local(2026, 12, 28, 10)
      shown = lambda do
        shop.note_troubles!
        ask(:get)['connections'].sole.slice('problem', 'problem_site', 'sites')
      end
      site = ->(key, title, state, at = nil) { { 'key' => key, 'title' => title, 'state' => state, 'since' => at.as_json } }

      # As before the first reading of this version, which has a list for each.
      expect(shown.call).to eq('problem' => nil, 'problem_site' => nil,
                               'sites' => [site.call('prom', 'Prom.ua', 'not_read'), site.call('bigl', 'Bigl', 'not_read')])

      prom, bigl = %w[prom bigl].map { |key| create(:inclamo_marketplace_feed, connection: shop, key: key) }
      prom.update!(cursor: '2026-12-28T10:00:00 #1')
      bigl.update!(problem: 'not_given', problem_at: since)
      expect(shown.call).to eq('problem' => nil, 'problem_site' => nil,
                               'sites' => [site.call('prom', 'Prom.ua', 'working'), site.call('bigl', 'Bigl', 'not_given', since)])

      bigl.update!(problem: 'no_answer', cursor: '2026-12-28T10:00:00 #1')
      expect(shown.call).to eq('problem' => 'no_answer', 'problem_site' => 'bigl',
                               'sites' => [site.call('prom', 'Prom.ua', 'working'), site.call('bigl', 'Bigl', 'no_answer', since)])
    end

    it 'keeps the form of a platform taken off the list for the shops that use it' do
      with_modified_env(INCLAMO_MARKETPLACES: '') do
        expect(ask(:get)).to include('platforms' => [], 'connections' => [])
        create(:inclamo_marketplace_connection, :with_inbox, account: account)
        expect(ask(:get)).to include('platforms' => [prom.merge('offered' => false)], 'connections' => [include('status' => 'connected')])
      end
    end

    it 'lists a shop of a platform this version does not know' do
      create(:inclamo_marketplace_connection, account: account).update_columns(platform: 'no-such-market')

      body = ask(:get)

      expect(body['platforms'].pluck('key')).to eq(['prom'])
      expect(body['connections'].first).to include('platform' => 'no-such-market', 'title' => 'no-such-market', 'counterpart' => nil)
    end

    it 'says when the installation cannot keep a key' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

      expect(ask(:get)['encryption_configured']).to be(false)
    end
  end

  describe 'connecting a shop' do
    it 'asks the platform with the key and answers the shop with its inbox' do
      asked = prom_answers

      body = ask(:post, **shop)

      expect(response).to have_http_status(:created)
      expect(asked).to have_been_requested.once
      expect(body).to include('platform' => 'prom', 'name' => 'Example Shop', 'status' => 'connected', 'problem' => nil, 'counterpart' => 'buyer',
                              'inbox_name' => 'Prom.ua · Example Shop', 'credential_expires_on' => '2027-03-31', 'last_success_at' => be_present)
      expect(ask(:get)['connections']).to eq([body])
      expect(Inbox.find(body['inbox_id']).account).to eq(account)
    end

    it 'takes a key without a day' do
      prom_answers

      expect(ask(:post, **shop.except(:credential_expires_on))).to include('status' => 'connected', 'credential_expires_on' => nil)
    end

    it 'refuses a platform that is not offered and a form that is not filled in, and makes nothing' do
      with_modified_env(INCLAMO_MARKETPLACES: '') do
        expect(ask(:post, **shop)).to eq('error' => 'platform_not_offered', 'message' => 'This marketplace cannot be connected on this helpdesk.')
      end
      expect(response).to have_http_status(:unprocessable_entity)
      { name: 'name', credentials: 'token' }.each do |left_out, field|
        expect(ask(:post, **shop.except(left_out))).to include('error' => 'field_missing', 'field' => field)
      end
      expect(ask(:post, **shop, credentials: key)).to include('error' => 'field_missing', 'field' => 'token', 'message' => 'Fill in "Key".')
      expect(ask(:post, **shop, credential_expires_on: 'soon')).to include('error' => 'field_missing', 'field' => 'credential_expires_on')
      expect(response).to have_http_status(:unprocessable_entity)
      expect([Inclamo::MarketplaceConnection.count, account.inboxes.count]).to eq([0, 0])
    end

    it 'refuses a day no key of the platform can end on, and says how long one lives' do
      with_modified_env(INCLAMO_MARKETPLACES: 'monomarket', INCLAMO_MARKETPLACE_MONOMARKET_URL: 'https://seller-api.monomarket.example') do
        [[:en, 'Enter a day after today. A key lives 180 days at most.'],
         [:uk, 'Введіть день після сьогоднішнього. Ключ діє щонайбільше 180 днів.']].each do |language, words|
          account.update!(locale: language)
          expect(ask(:post, **shop, platform: 'monomarket', credential_expires_on: 200.days.from_now.to_date.iso8601))
            .to eq('error' => 'day_impossible', 'field' => 'credential_expires_on', 'days' => 180, 'message' => words)
        end
      end
      expect(response).to have_http_status(:unprocessable_entity)
      expect(a_request(:any, /monomarket/)).not_to have_been_made
      expect([Inclamo::MarketplaceConnection.count, account.inboxes.count]).to eq([0, 0])
    end

    it "tells a wrong key, a missing right and no answer apart, in the account's language, and makes nothing" do
      account.update!(locale: 'uk')

      prom_answers(status: 401)
      expect(ask(:post, **shop)).to eq('error' => 'key_refused', 'message' => 'Prom.ua не приймає цей ключ. Він неправильний або застарів.')
      expect(response).to have_http_status(:unprocessable_entity)

      prom_answers(status: 403)
      expect(ask(:post, **shop)).to eq('error' => 'right_missing', 'right' => 'Чат: читання та запис',
                                       'message' => 'Ключ працює, але не має доступу до чатів. Відкрийте йому «Чат: читання та запис» у кабінеті.')
      expect(response).to have_http_status(:unprocessable_entity)

      stub_request(:get, rooms).with(query: hash_including({})).to_timeout
      expect(ask(:post, **shop)).to eq('error' => 'no_answer', 'message' => 'Prom.ua не відповідає. Спробуйте за кілька хвилин.')
      expect(response).to have_http_status(:bad_gateway)

      expect([Inclamo::MarketplaceConnection.count, account.inboxes.count]).to eq([0, 0])
    end

    it 'refuses a shop connected already, here or in another account, without naming where' do
      prom_answers
      prom_answers(token: 'another-key-of-the-shop')
      other = create(:account, name: 'Other Company')
      create(:inclamo_marketplace_connection, account: other, credentials: { token: key }, external_account_id: '500', name: 'Taken Shop')

      [key, 'another-key-of-the-shop'].each do |token|
        expect(ask(:post, **shop, credentials: { token: token }))
          .to eq('error' => 'connected_elsewhere', 'message' => 'This shop is already connected on this installation.')
        expect(response).to have_http_status(:unprocessable_entity)
      end
      expect(account.inboxes.count).to eq(0)
    end

    it 'is refused without encryption keys' do
      allow(Chatwoot).to receive(:encryption_configured?).and_return(false)

      expect(ask(:post, **shop)).to include('error' => 'encryption_missing', 'message' => be_present)
      expect(response).to have_http_status(:unprocessable_entity)
    end
  end

  describe 'another key' do
    let!(:connection) do
      create(:inclamo_marketplace_connection, :with_inbox, account: account, credentials: { token: 'the-old-key' }, external_account_id: '500',
                                                           credential_expires_on: Date.new(2027, 1, 31))
    end
    let(:path) { "/#{connection.id}/credentials" }

    it 'keeps the shop with its inbox and takes the day given with it' do
      prom_answers

      body = ask(:put, path, credentials: { token: key }, credential_expires_on: '2027-06-30')

      expect(response).to have_http_status(:ok)
      expect(body).to include('id' => connection.id, 'status' => 'connected', 'inbox_id' => connection.inbox_id,
                              'credential_expires_on' => '2027-06-30')
      expect(connection.reload.credentials).to eq('token' => key)
    end

    it 'needs its day where the platform asks for one, and the API description says so' do
      shop = create(:inclamo_marketplace_connection, :with_inbox, account: account, platform: 'monomarket',
                                                                  credential_expires_on: Date.new(2027, 1, 31))
      [{ credentials: { token: 'another-monomarket-key' } }, { credential_expires_on: nil }].each do |change|
        expect(ask(:put, "/#{shop.id}/credentials", **change)).to include('error' => 'field_missing', 'field' => 'credential_expires_on')
      end

      described = YAML.safe_load_file(Rails.root.join('custom/swagger/inclamo.yml'), permitted_classes: [Date, Time], aliases: true)
      call = described.dig('paths', '/api/v1/accounts/{account_id}/inclamo/marketplaces/connections/{id}/credentials', 'put')
      expect(call['description'].squish).to include('the form marks the day as `required`').and(include('`field_missing`'))
      expect(described.dig('components', 'schemas', 'MarketplaceKeyDay', 'description')).to include('`required`')
    end

    it 'of another shop is refused, and the old one stays' do
      prom_answers(shop_number: '900')

      expect(ask(:put, path, credentials: { token: key })).to include('error' => 'another_shop', 'message' => /belongs to another shop/)
      expect(response).to have_http_status(:unprocessable_entity)
      expect(connection.reload).to have_attributes(credentials: { 'token' => 'the-old-key' }, credential_expires_on: Date.new(2027, 1, 31))
    end

    it 'may be left out to change only the day, or to take it off, without asking the platform' do
      expect(ask(:put, path, credential_expires_on: '2027-09-30')).to include('credential_expires_on' => '2027-09-30', 'status' => 'connected')
      expect(ask(:put, path, credentials: { token: '' }, credential_expires_on: nil)).to include('credential_expires_on' => nil)
      expect(response).to have_http_status(:ok)
      expect(connection.reload.credentials).to eq('token' => 'the-old-key')

      expect(ask(:put, path, credentials: { token: '' })).to include('error' => 'field_missing', 'field' => 'token')
    end

    it 'brings a disconnected shop back to its inbox, also on a platform no longer offered' do
      connection.disconnect!
      expect(ask(:put, path, credential_expires_on: '2027-09-30')).to include('error' => 'field_missing', 'field' => 'token')
      prom_answers

      with_modified_env(INCLAMO_MARKETPLACES: '') do
        expect(ask(:put, path, credentials: { token: key }))
          .to include('status' => 'connected', 'inbox_id' => connection.inbox_id, 'disconnected_at' => nil)
      end
    end

    it 'finds nothing once the inbox was deleted' do
      connection.inbox.destroy!

      ask(:put, path, credentials: { token: key })

      expect(response).to have_http_status(:not_found)
      expect(ask(:get)['connections']).to eq([])
    end
  end

  describe 'disconnecting' do
    it 'erases the key, keeps the inbox and its conversations, and may be asked twice' do
      connection = create(:inclamo_marketplace_connection, :with_inbox, account: account)
      conversation = create(:conversation, account: account, inbox: connection.inbox)

      2.times do
        ask(:delete, "/#{connection.id}")
        expect(response).to have_http_status(:no_content)
      end

      expect(connection.reload).to have_attributes(status: 'disconnected', credentials: nil, credential_digest: nil)
      expect(Conversation.exists?(conversation.id)).to be(true)
      expect(ask(:get)['connections'].first).to include('status' => 'disconnected', 'inbox_id' => connection.inbox_id)
    end
  end

  describe 'the key' do
    # What a request leaves in the log, SQL included, at the most talkative level.
    def logged(&)
      lines = StringIO.new
      logger = ActiveSupport::Logger.new(lines, level: :debug)
      allow(Rails).to receive(:logger).and_return(logger)
      allow(ActionController::Base).to receive(:logger).and_return(logger)
      allow(ActiveRecord::Base).to receive(:logger).and_return(logger)
      yield
      lines.string
    end

    it 'is in no answer: not of connecting, replacing, the list or the inbox' do
      prom_answers
      prom_answers(token: 'the-second-key-of-the-shop')
      answers = []

      answers << ask(:post, **shop).to_json
      record = Inclamo::MarketplaceConnection.last
      digests = [record.credential_digest]
      answers << ask(:put, "/#{record.id}/credentials", credentials: { token: 'the-second-key-of-the-shop' }).to_json
      digests << record.reload.credential_digest
      answers << ask(:get).to_json
      get "/api/v1/accounts/#{account.id}/inboxes/#{record.inbox_id}", headers: admin.create_new_auth_token, as: :json
      answers << response.body

      expect(answers).to all(include('Example Shop'))
      expect(answers.join).not_to match(/#{key}|the-second-key-of-the-shop|#{digests.join('|')}/)
    end

    it 'is in no line of the log, whatever became of it' do
      prom_answers
      written = logged do
        ask(:post, **shop)
        ask(:post, **shop)
        prom_answers(status: 401)
        ask(:put, "/#{Inclamo::MarketplaceConnection.last.id}/credentials", credentials: { token: key })
      end

      expect(response).to have_http_status(:unprocessable_entity)
      expect(written).to include('INSERT INTO "inclamo_marketplace_connections"').and match(/"credentials" ?=> ?"\[FILTERED\]"/)
      expect(written).not_to include(key)
    end

    context 'when the installation reports to Sentry' do
      include_context 'with reports to Sentry'

      it 'is in no report, neither of an error nor of how long a request took' do
        prom_answers
        connection = create(:inclamo_marketplace_connection, account: account)
        allow_any_instance_of(Inbox).to receive(:add_members).and_raise(Redis::CannotConnectError) # rubocop:disable RSpec/AnyInstance
        allow_any_instance_of(Inclamo::MarketplaceConnection).to receive(:make_feeds_due!).and_raise('no feeds today') # rubocop:disable RSpec/AnyInstance

        expect { ask(:post, **shop) }.to raise_error(Redis::CannotConnectError)
        expect { ask(:put, "/#{connection.id}/credentials", credentials: { token: key }) }.to raise_error('no feeds today')

        expect(reports.pluck('type')).to eq(%w[event transaction] * 2)
        expect(reports.map { |report| report['request']['data'] }).to all(include('credentials' => '[FILTERED]'))
        expect(reports.first['request']['data']).to include('platform' => 'prom', 'name' => 'Example Shop')
        expect(reports.to_json).not_to include(key)
      end
    end

    it 'is hidden whatever its fields are called and wherever it stands, and a similar name is not' do
      filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)

      shown = filter.filter('credentials' => { 'login' => 'shop@example.com', 'deep' => { 'part' => 'x' } }, 'credentials_count' => 'kept',
                            'connection' => { 'credentials' => { 'login' => 'shop@example.com' }, 'name' => 'Example Shop' }, 'platform' => 'prom')

      expect(shown).to eq('credentials' => '[FILTERED]', 'credentials_count' => 'kept', 'platform' => 'prom',
                          'connection' => { 'credentials' => '[FILTERED]', 'name' => 'Example Shop' })
    end
  end

  describe 'the words of a refusal' do
    let(:words) { ->(locale) { I18n.t('inclamo.marketplaces', locale: locale) } }

    it 'are there in English and in Ukrainian, with the same places to fill in' do
      flat = lambda do |tree, path = []|
        tree.flat_map do |name, value|
          value.is_a?(Hash) ? flat.call(value, path + [name]) : [[(path + [name]).join('.'), value.scan(/%{\w+}/).sort]]
        end.sort
      end

      expect(flat.call(words.call(:uk))).to eq(flat.call(words.call(:en)))
      expect(words.call(:en)[:errors].keys).to include(:platform_not_offered, :key_refused, :right_missing, :no_answer, :connected_elsewhere,
                                                       :another_shop, :encryption_missing, :field_missing, :day_impossible, :forbidden)
    end

    it 'have a right for an adapter that does not say which one is missing' do
      allow(Inclamo::Marketplaces::Connect).to receive(:call).and_raise(Inclamo::Marketplaces::Refusal, :right_missing)

      expect(ask(:post, **shop)).to include('error' => 'right_missing', 'right' => 'Read chats', 'message' => /Open "Read chats"/)
    end

    it 'name support requests on monomarket, which has no chats either' do
      allow(Inclamo::Marketplaces::Connect).to receive(:call).and_raise(Inclamo::Marketplaces::Refusal, :right_missing)
      said = -> { ask(:post, platform: 'monomarket', name: 'Example Shop', credentials: { token: key })['message'] }

      with_modified_env(INCLAMO_MARKETPLACES: 'monomarket') do
        expect(said.call).to start_with('monomarket does not let this key read support requests.')
        account.update!(locale: 'uk')
        expect(said.call).to start_with('monoмаркет не дозволяє цьому ключу читати звернення підтримки.')
      end
    end

    describe 'on Epicentr, which has no chats' do
      include EpicentrOrders

      around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'epicentr') { example.run } }

      it 'say what the key may not read, and are the common ones for the rest' do
        said = lambda do |how|
          epicentr_refuses(how)
          ask(:post, platform: 'epicentr', name: 'Example Shop', credentials: { token: key })['message']
        end

        expect(said.call(:no_right)).to eq('The key works but may not read orders and their comments. ' \
                                           'Check in the Epicentr cabinet what the company and the key may do.')
        account.update!(locale: 'uk')
        expect(said.call(:no_right)).to eq('Ключ працює, але не має доступу до замовлень і коментарів до них. ' \
                                           'Перевірте в кабінеті Епіцентру, що дозволено компанії та ключу.')
        expect(said.call(:wrong_key)).to eq('Епіцентр не приймає цей ключ. Він неправильний або застарів.')
      end
    end
  end

  context 'with a platform whose other side is not the buyer' do
    include_context 'with the test marketplace'

    it 'says so of the platform and of its shops' do
      test_market.other_side = :platform_operator
      create(:inclamo_marketplace_connection, account: account, platform: 'test')

      body = ask(:get)

      expect(body['platforms'].map { |one| one.values_at('key', 'offered', 'counterpart') })
        .to eq([['prom', true, 'buyer'], ['test', true, 'platform_operator']])
      expect(body['connections'].first).to include('counterpart' => 'platform_operator')
    end
  end
end
