# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

RSpec.describe 'Inclamo comments of Pages and Instagram accounts API', type: :request do
  let(:account) { create(:account) }
  let(:administrator) { create(:user, account: account, role: :administrator, display_name: 'Olena') }
  let(:agent) { create(:user, account: account, role: :agent) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta/comments" }
  let(:page) { "facebook:#{MetaStubs::PAGE_ID}" }
  let(:instagram) { "instagram:#{MetaStubs::INSTAGRAM_ID}" }
  let(:drafts) { { product_question: 'draft', link_request: 'draft' } }
  let(:messages) { MetaAccessStubs::MESSAGES }
  let(:rows) { -> { Inclamo::MetaCommentSource.order(:id).map(&:attributes) } }

  around { |example| offering_comments { example.run } }

  before { use_facebook_app }

  def ask(verb, path = '', as: administrator, **params)
    public_send(verb, "#{url}#{path}", params: params, headers: as.create_new_auth_token, as: (:json unless verb == :get))
    response.parsed_body
  end

  def set_up(source = page, modes: drafts, **)
    ask(:post, source: source, modes: modes, **)
  end

  def renew(source = page, user_token: MetaAccessStubs::LOGIN, **)
    ask(:post, '/access', source: source, user_token: user_token, **)
  end

  def refused(code, status)
    [response.status, response.parsed_body['error']] == [status, code] && response.parsed_body['message'].present? &&
      response.parsed_body['message'].exclude?('ranslation missing')
  end

  describe 'the list' do
    it 'says of each source what Meta allows and what was set up' do
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['instagram_manage_comments'])
      set_up_comments(inbox, activated_by: administrator, subscription_status: 'failed', subscription_problem: 'permission',
                             subscription_checked_at: Time.utc(2026, 12, 2))

      given = ask(:get)

      expect(response).to have_http_status(:ok)
      expect(given.except('sources')).to eq('app' => true, 'receiver' => true, 'ai' => true)
      expect(given['sources']).to eq(
        [
          { 'id' => page, 'network' => 'facebook', 'inbox_id' => inbox.id, 'name' => 'Example Boots',
            'access' => { 'status' => 'ok', 'missing' => [], 'receive' => true, 'answer' => true, 'private_messages' => true },
            'setup' => {
              'activated_at' => '2026-12-01T09:00:00Z', 'activated_by' => { 'id' => administrator.id, 'name' => 'Olena' },
              'modes' => { 'product_question' => 'draft', 'link_request' => 'draft', 'complaint' => 'staff', 'criticism' => 'staff',
                           'insult' => 'staff', 'team_request' => 'staff', 'spam' => 'skip' },
              'no_answer' => 'staff',
              'subscription' => { 'status' => 'failed', 'problem' => 'permission', 'checked_at' => '2026-12-02T00:00:00Z' }
            } },
          { 'id' => instagram, 'network' => 'instagram', 'inbox_id' => inbox.id, 'name' => 'Example Boots',
            'access' => { 'status' => 'permission', 'missing' => ['instagram_manage_comments'], 'receive' => false, 'answer' => false,
                          'private_messages' => true },
            'setup' => nil }
        ]
      )
      expect(given['sources'].first['setup']['modes'].keys).to eq(%w[product_question link_request complaint criticism insult team_request spam])
    end

    it 'has every kind of comment also of a source that was set up before there was one of them' do
      stub_grants
      setup = set_up_comments(inbox)
      setup.update_columns(modes: setup.modes.except('team_request')) # rubocop:disable Rails/SkipsModelValidations

      expect(ask(:get)['sources'].first['setup']['modes']).to include('team_request' => 'staff')
      expect(set_up['source']['setup']['modes']).to include('team_request' => 'staff')
      expect(response).to have_http_status(:ok)
    end

    it 'is remembered for a minute and asked for afresh when told to' do
      stub_grants
      2.times { ask(:get) }
      expect(grants_calls).to have_been_made.once

      ask(:get, fresh: '1')
      expect(grants_calls).to have_been_made.twice
    end

    it 'has every Page, one that Meta says nothing of too' do
      other = create_page_inbox(account, page_id: '100000000000002', token: 'other-token-for-specs', name: 'Example Sandals')
      stub_grants
      stub_grants('other-token-for-specs', answer: meta_error(4), status: 403)

      given = ask(:get)

      expect(response).to have_http_status(:ok)
      expect(given['sources'].pluck('id', 'inbox_id')).to eq([[page, inbox.id], [instagram, inbox.id], ['facebook:100000000000002', other.id]])
      expect(given['sources'].last['access']).to eq('status' => 'rate_limited', 'missing' => [], 'receive' => nil, 'answer' => nil,
                                                         'private_messages' => nil)
    end

    it 'is empty without a Page' do
      allow(Facebook::Messenger::Subscriptions).to receive(:unsubscribe)
      inbox.destroy!

      expect(ask(:get)).to eq('app' => true, 'receiver' => true, 'ai' => true, 'sources' => [])
    end

    it 'says that there is no Facebook app and no receiver, and asks Meta nothing then' do
      use_facebook_app(secret: nil)

      given = ask(:get)

      expect(given).to include('app' => false, 'receiver' => false)
      unsaid = { 'status' => 'unavailable', 'missing' => [], 'receive' => nil, 'answer' => nil, 'private_messages' => nil }
      expect(given['sources'].pluck('access').uniq).to eq([unsaid])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'has nothing of what another account set up for the same Page' do
      stub_grants
      set_up_comments(create_page_inbox(create(:account)))

      expect(ask(:get)['sources'].pluck('setup')).to eq([nil, nil])
    end
  end

  describe 'setting up' do
    it 'starts one source at the time of the server and has Facebook send its comments' do
      stub_grants
      subscription = stub_subscription

      freeze_time do
        setup = set_up(modes: { product_question: 'automatic', link_request: 'draft' }, activated_at: '2020-01-01T00:00:00Z')['source']['setup']

        expect(response).to have_http_status(:created)
        now = Time.current.utc.iso8601
        expect(setup).to include('activated_at' => now, 'activated_by' => { 'id' => administrator.id, 'name' => 'Olena' },
                                 'subscription' => { 'status' => 'active', 'problem' => nil, 'checked_at' => now })
        expect(setup['modes']).to include('product_question' => 'automatic', 'link_request' => 'draft', 'spam' => 'skip')
        expect(setup['no_answer']).to eq('staff')
      end
      expect(subscription.fields).to match_array([*messages, 'feed'])
      expect(ask(:get)['sources'].to_h { |source| [source['id'], source['setup'].present?] }).to eq(page => true, instagram => false)
    end

    it 'starts with what is to happen when the AI has no answer, if that is said' do
      stub_grants
      stub_subscription

      expect(set_up(no_answer: 'skip')['source']['setup']['no_answer']).to eq('skip')
      expect(response).to have_http_status(:created)
      expect(set_up(no_answer: 'skip')['source']['setup']['no_answer']).to eq('skip')
      expect(response).to have_http_status(:ok)

      # Another choice is not taken in this way, said or not.
      [{ no_answer: 'staff' }, {}].each do |said|
        expect(set_up(**said)['source']['setup']['no_answer']).to eq('skip')
        expect(refused('already_set_up', 409)).to be(true)
      end
    end

    it 'starts Instagram by itself, without the comments of the Page' do
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['pages_read_user_content'])
      subscription = stub_subscription

      expect(set_up(instagram)['source']['setup']['subscription']).to include('status' => 'active')
      expect(subscription.writes).to eq([])
    end

    it 'may start where comments come in and cannot be answered yet' do
      stub_grants(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['pages_manage_engagement'])
      stub_subscription

      expect(set_up['source']['access']).to include('status' => 'permission', 'receive' => true, 'answer' => false)
      expect(response).to have_http_status(:created)
    end

    it 'changes nothing the second time' do
      stub_grants
      stub_subscription
      set_up
      before = rows.call

      travel_to(1.hour.from_now) do
        expect(set_up['source']['setup']['activated_at']).to eq(before.first['activated_at'].iso8601)
        expect(response).to have_http_status(:ok)

        other = set_up(modes: { product_question: 'automatic', link_request: 'draft' })
        expect(other['source']['setup']['modes']).to include('product_question' => 'draft')
        expect(refused('already_set_up', 409)).to be(true)
      end
      expect(rows.call).to eq(before)
    end

    it 'is done once by two people at the same moment' do
      # The other one is first, after this one has looked.
      stub_request(:get, %r{/debug_token\?}).to_return do
        set_up_comments(inbox) unless Inclamo::MetaCommentSource.exists?
        { status: 200, body: token_answer.to_json }
      end

      set_up
      expect(response).to have_http_status(:ok)

      Inclamo::MetaCommentSource.delete_all
      expect(set_up(modes: drafts.merge(link_request: 'automatic'))['source']['setup']['activated_at']).to eq('2026-12-01T09:00:00Z')
      expect(refused('already_set_up', 409)).to be(true)
      expect(Inclamo::MetaCommentSource.count).to eq(1)
      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    end

    it 'keeps what was set up when Facebook refuses the subscription' do
      stub_grants
      stub_subscription
      stub_request(:post, subscribed_apps).to_return(status: 403, body: meta_fixture('subscription_refused').to_json)

      expect(set_up['source']['setup']['subscription']).to include('status' => 'failed', 'problem' => 'permission')
      expect(response).to have_http_status(:created)
    end

    it 'takes a choice for both kinds and for no other' do
      [nil, 'draft', {}, { product_question: 'draft' }, { product_question: 'draft', link_request: 'staff' }, drafts.merge(spam: 'skip'),
       { product_question: 'draft', link_request: { a: 1 } }].each do |modes|
        set_up(modes: modes)
        expect(refused('invalid_modes', 422)).to be(true)
      end
      expect(rows.call).to eq([])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'takes two answers to what happens when the AI has none, and no other' do
      [nil, '', 'draft', ['skip'], { a: 1 }, true].each do |wrong|
        set_up(no_answer: wrong)
        expect(refused('invalid_no_answer', 422)).to be(true)
      end
      expect(rows.call).to eq([])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'is not possible while nothing takes the comments in' do
      use_facebook_app(secret: nil)
      set_up

      expect(refused('receiver_not_ready', 422)).to be(true)
      expect(rows.call).to eq([])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'needs the permission as it is now, not as it was a minute ago' do
      stub_grants
      ask(:get)
      stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)

      expect(set_up['source']['access']).to include('status' => 'permission', 'receive' => false)
      expect(refused('permission_missing', 422)).to be(true)

      stub_grants(answer: meta_fixture('page_token_dead'))
      expect(set_up['source']['access']['status']).to eq('reconnect')
      expect(refused('permission_missing', 422)).to be(true)
      expect(rows.call).to eq([])
    end

    it 'does not start on a guess when Meta says nothing' do
      stub_grants(answer: meta_error(190), status: 401)

      set_up

      expect(refused('meta_unavailable', 502)).to be(true)
      expect(rows.call).to eq([])
    end

    # An inbox may have been made with the id of any Page, which is public.
    it "is refused with another Page's token, and that Page is left alone" do
      stub_grants(answer: token_answer(profile_id: '100000000000002'))

      expect(set_up['source']['access']).to include('status' => 'reconnect', 'receive' => false)

      expect(refused('permission_missing', 422)).to be(true)
      expect(rows.call).to eq([])
      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    end

    # Runs `loss` while Meta is being asked.
    def losing
      administrator
      stub_request(:get, %r{/debug_token\?}).to_return do
        yield
        { status: 200, body: token_answer.to_json }
      end
    end

    it 'is refused to who lost the role while Meta was asked, though still a member of the inbox' do
      create(:inbox_member, inbox: inbox, user: administrator)
      losing { AccountUser.where(user: administrator).update_all(role: :agent) } # rubocop:disable Rails/SkipsModelValidations

      set_up

      expect(refused('forbidden', 403)).to be(true)
      expect(rows.call).to eq([])
    end

    it 'is refused when the source is gone by then' do
      losing { Channel::FacebookPage.where(id: inbox.channel_id).update_all(instagram_id: '5') } # rubocop:disable Rails/SkipsModelValidations

      set_up(instagram)

      expect(refused('source_not_found', 404)).to be(true)
      expect(rows.call).to eq([])
    end

    it "changes nothing of the inbox, of its bot or of Chatwoot's settings" do
      stub_grants
      stub_subscription
      bot = create(:agent_bot, account: account)
      AgentBotInbox.create!(inbox: inbox, agent_bot: bot)
      stored = lambda do
        [Inbox.find(inbox.id), Channel::FacebookPage.find(inbox.channel_id), *AgentBotInbox.where(inbox_id: inbox.id), AgentBot.find(bot.id),
         Account.find(account.id), *InboxMember.where(inbox_id: inbox.id)].map(&:attributes)
      end
      before = stored.call

      [page, instagram].each { |source| set_up(source, modes: { product_question: 'automatic', link_request: 'automatic' }) }

      expect(rows.call.size).to eq(2)
      expect(stored.call).to eq(before)
    end
  end

  describe 'where the operator has the AI off for comments' do
    around { |example| offering_comments(ai: '0') { example.run } }

    before do
      stub_grants
      stub_subscription
    end

    it 'says so with the list' do
      expect(ask(:get)).to include('app' => true, 'receiver' => true, 'ai' => false)
    end

    it 'starts with drafts that a person checks and the team for the rest, which holds once the AI is switched on' do
      expect(set_up['source']['setup']).to include('modes' => a_hash_including('product_question' => 'draft', 'link_request' => 'draft'),
                                                   'no_answer' => 'staff')
      expect(response).to have_http_status(:created)
      set_up(no_answer: 'staff')
      expect(response).to have_http_status(:ok)

      setup = offering_comments { ask(:get) }['sources'].first['setup']
      expect(setup['modes'].values.uniq).to eq(%w[draft staff skip])
      expect(setup['no_answer']).to eq('staff')
    end

    it 'keeps what was chosen for a source before, automatic sending too, which holds once the AI is switched on' do
      modes = Inclamo::Meta::Comments.modes('product_question' => 'automatic', 'link_request' => 'draft')
      set_up_comments(inbox, modes: modes, no_answer: 'skip')

      set_up(no_answer: 'staff')
      expect(refused('already_set_up', 409)).to be(true)

      expect(offering_comments { ask(:get) }['sources'].first['setup']).to include('modes' => modes, 'no_answer' => 'skip')
    end

    it 'takes no choice about the AI, neither at the start nor later' do
      by_itself = %i[product_question link_request].map { |kind| { modes: drafts.merge(kind => 'automatic') } }
      [*by_itself, { no_answer: 'skip' }].each do |choice|
        set_up(**choice)
        expect(refused('ai_not_offered', 422)).to be(true), choice.to_s
      end
      expect(rows.call).to eq([])

      set_up_comments(inbox)
      %w[skip staff].each do |no_answer|
        ask(:patch, source: page, no_answer: no_answer)
        expect(refused('ai_not_offered', 422)).to be(true), no_answer
      end
      expect(rows.call.sole['no_answer']).to eq('staff')
    end
  end

  describe 'changing what happens when the AI has no answer' do
    def change(no_answer, source: page, **)
      ask(:patch, source: source, no_answer: no_answer, **)
    end

    it 'changes that of this source, both ways, and nothing else' do
      stub_grants
      set_up_comments(inbox, activated_by: administrator, subscription_status: 'active')
      set_up_comments(inbox, network: 'instagram')
      before = rows.call.map { |row| row.except('updated_at') }

      # What cannot be changed is not, whatever else is sent.
      given = change('skip', modes: { product_question: 'automatic', link_request: 'automatic' }, activated_at: '2020-01-01T00:00:00Z')
      expect(response).to have_http_status(:ok)
      expect(given['source']).to include('id' => page, 'access' => a_hash_including('status' => 'ok'))
      expect(given['source']['setup']).to include('no_answer' => 'skip', 'activated_at' => '2026-12-01T09:00:00Z',
                                                  'modes' => a_hash_including('product_question' => 'draft'))
      expect(rows.call.map { |row| row.except('updated_at') }).to eq([before.first.merge('no_answer' => 'skip'), before.last])

      expect(change('staff')['source']['setup']['no_answer']).to eq('staff')
      expect(rows.call.map { |row| row.except('updated_at') }).to eq(before)
      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    end

    it 'is possible at any time: without an access, and while nothing takes the comments in' do
      setup = set_up_comments(inbox)
      stub_grants(answer: meta_fixture('page_token_dead'))
      expect(change('skip')['source']['access']['status']).to eq('reconnect')
      expect(setup.reload.no_answer).to eq('skip')

      use_facebook_app(secret: nil)
      change('staff')
      expect(response).to have_http_status(:ok)
      expect(setup.reload.no_answer).to eq('staff')
    end

    it 'needs no answer of Meta' do
      setup = set_up_comments(inbox)
      stub_request(:get, %r{/debug_token\?}).to_timeout

      expect(change('skip')['source']['access']['status']).to eq('unavailable')
      expect(response).to have_http_status(:ok)
      expect(setup.reload.no_answer).to eq('skip')
    end

    it 'takes two answers and no other' do
      setup = set_up_comments(inbox)

      [nil, '', 'draft', 'STAFF', ['skip'], { a: 1 }, true].each do |wrong|
        change(wrong)
        expect(refused('invalid_no_answer', 422)).to be(true)
      end
      ask(:patch, source: page)
      expect(refused('invalid_no_answer', 422)).to be(true)
      expect(setup.reload.no_answer).to eq('staff')
    end

    it 'starts nothing where nothing is set up' do
      change('skip')

      expect(refused('not_set_up', 422)).to be(true)
      expect(rows.call).to eq([])
    end

    it 'reaches nothing that another account set up for the same Page' do
      stub_grants
      theirs = set_up_comments(create_page_inbox(create(:account)))
      change('skip')
      expect(refused('not_set_up', 422)).to be(true)

      ours = set_up_comments(inbox)
      change('skip')
      expect([ours, theirs].map { |setup| setup.reload.no_answer }).to eq(%w[skip staff])
    end
  end

  describe 'a new login' do
    before { stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS) }

    it 'is taken and answered with both sources of the inbox as they are now' do
      create_page_inbox(account, page_id: '100000000000002', token: 'other-token-for-specs')
      stub_grants('other-token-for-specs')
      ask(:get)
      stub_login(scopes: MetaAccessStubs::ALL_PERMISSIONS - ['instagram_manage_comments'])

      given = renew(instagram)

      expect(response).to have_http_status(:ok)
      expect(given.keys).to eq(['sources'])
      expect(given['sources'].map { |source| [source['id'], source['access']['status']] }).to eq([[page, 'ok'], [instagram, 'permission']])
      expect(inbox.channel.reload.page_access_token).to eq(MetaAccessStubs::NEW_TOKEN)
    end

    # An error tracker reports a request with its body and parameters.
    it 'is not left in the request for whoever reports it' do
      stub_login

      [:json, nil].each do |body|
        post "#{url}/access", params: { source: page, user_token: MetaAccessStubs::LOGIN }, headers: administrator.create_new_auth_token, as: body

        expect(response).to have_http_status(:ok)
        left = [request.params, request.request_parameters, request.env['rack.input'].read, request.env.values.grep(Hash),
                request.env.values.grep(Array), request.env.values.grep(String), Rack::Request.new(request.env).POST]
        expect(left.to_s).to include(page)
        expect(left.to_s).not_to include(MetaAccessStubs::LOGIN)
      end
    end

    it 'names what it could not do any more' do
      stub_login(scopes: MetaAccessStubs::ALL_PERMISSIONS - %w[instagram_manage_messages])

      expect(renew['lost']).to eq(['instagram_manage_messages'])
      expect(refused('fewer_permissions', 422)).to be(true)
      expect(inbox.channel.reload.page_access_token).to eq(MetaStubs::PAGE_TOKEN)
    end

    it 'is refused for its own reasons, and Meta that does not answer is not one of them' do
      stub_login(pages: { data: [] })
      expect(renew.keys).to eq(%w[error message])
      expect(refused('page_not_offered', 422)).to be(true)

      renew(user_token: nil)
      expect(refused('login_refused', 422)).to be(true)

      stub_request(:get, %r{/oauth/access_token\?}).to_timeout
      renew
      expect(refused('meta_unavailable', 502)).to be(true)

      use_facebook_app(id: nil)
      renew
      expect(refused('not_configured', 422)).to be(true)
      expect(inbox.channel.reload.page_access_token).to eq(MetaStubs::PAGE_TOKEN)
    end

    it 'is not taken from who lost the role meanwhile' do
      administrator
      stub_login
      stub_request(:get, %r{/debug_token\?input_token=#{MetaAccessStubs::NEW_TOKEN}}).to_return do
        AccountUser.where(user: administrator).update_all(role: :agent) # rubocop:disable Rails/SkipsModelValidations
        { status: 200, body: token_answer.to_json }
      end

      renew

      expect(refused('forbidden', 403)).to be(true)
      expect(inbox.channel.reload.page_access_token).to eq(MetaStubs::PAGE_TOKEN)
    end

    it 'is given also where nothing is set up, and leaves the subscription alone then' do
      stub_login

      renew

      expect(response).to have_http_status(:ok)
      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    end
  end

  describe 'trying the subscription again' do
    it 'is done for what is set up' do
      stub_grants
      setup = set_up_comments(inbox, subscription_status: 'failed', subscription_problem: 'unavailable')
      stub_subscription

      given = ask(:post, '/subscription', source: page)

      expect(response).to have_http_status(:ok)
      expect(given['source']['setup']['subscription']).to include('status' => 'active', 'problem' => nil)
      expect(setup.reload.activated_at).to eq(Time.utc(2026, 12, 1, 9))
    end

    it 'says how it stands while someone else is at it' do
      stub_grants
      set_up_comments(inbox, subscription_status: 'failed', subscription_problem: 'unavailable')
      key = "inclamo:meta:subscription:#{MetaStubs::PAGE_ID}"
      Redis::Alfred.set(key, 'someone', nx: true, ex: 60)

      given = ask(:post, '/subscription', source: page)['source']['setup']
      expect(given['subscription']).to include('status' => 'failed', 'problem' => 'unavailable')
      expect(a_request(:any, subscribed_apps)).not_to have_been_made
    ensure
      Redis::Alfred.delete(key)
    end

    it 'is refused where nothing is set up' do
      ask(:post, '/subscription', source: page)

      expect(refused('not_set_up', 422)).to be(true)
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end
  end

  describe 'who may' do
    let(:calls) do
      [[:get, '', {}], [:post, '', { source: page, modes: drafts }], [:post, '/access', { source: page, user_token: MetaAccessStubs::LOGIN }],
       [:post, '/subscription', { source: page }], [:patch, '', { source: page, no_answer: 'skip' }]]
    end

    # What was set up, the access and the Page at Meta are as they were.
    def nothing_happens
      set_up_comments(inbox, subscription_status: 'failed')
      before = [rows.call, inbox.channel.reload.attributes]
      yield
      expect([rows.call, inbox.channel.reload.attributes]).to eq(before)
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end

    it 'is an administrator, and not an agent of the inbox' do
      nothing_happens do
        calls.each do |verb, path, params|
          expect(ask(verb, path, as: agent, **params)).to eq('error' => 'forbidden', 'message' => 'Only administrators can set up comments.')
          expect(response).to have_http_status(:forbidden)
        end
      end
    end

    it 'is nobody in an account the installation does not name' do
      nothing_happens do
        offering_comments(accounts: "#{account.id}0") do
          calls.each do |verb, path, params|
            ask(verb, path, **params)
            expect(refused('not_offered', 404)).to be(true)
          end
          ask(:get, as: agent)
          expect(refused('forbidden', 403)).to be(true)
        end
      end
    end

    it 'is nobody outside the account' do
      nothing_happens do
        calls.each do |verb, path, params|
          ask(verb, path, as: create(:user, account: create(:account), role: :administrator), **params)
          expect(response).to have_http_status(:unauthorized)
          public_send(verb, "#{url}#{path}", params: params)
          expect(response).to have_http_status(:unauthorized)
        end
      end
    end

    it "is told the same of a source that is someone else's and one that does not exist" do
      create_page_inbox(create(:account), page_id: '100000000000002')
      nothing_happens do
        ['facebook:100000000000002', "instagram:#{MetaStubs::PAGE_ID}", 'nonsense', nil].each do |source|
          calls.drop(1).each do |verb, path, params|
            ask(verb, path, **params, source: source)
            expect(refused('source_not_found', 404)).to be(true)
          end
        end
      end
    end
  end

  it 'speaks the language of the account' do
    account.update!(locale: 'uk')

    expect(ask(:post, '/subscription', source: page)['message']).to eq('Коментарі тут не налаштовано.')
  end

  it 'has the same words in both languages' do
    errors = %i[en uk].map { |locale| I18n.t('inclamo.meta_comments.errors', locale: locale) }

    expect(errors.first.keys).to match_array(errors.last.keys)
    expect(errors.first.values & errors.last.values).to eq([])
  end

  it 'writes no token into the log, an answer, an address of its own or the queue' do
    stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)
    stub_login
    stub_subscription
    answers = []
    log = everything_logged do
      renew.then { answers << response.body }
      set_up.then { answers << response.body }
      ask(:get, fresh: '1').then { answers << response.body }
      ask(:post, '/subscription', source: page).then { answers << response.body }
      stub_meta_error('me/accounts', 190)
      renew.then { answers << response.body }
    end

    expect(log.include?('meta/comments/access')).to be(true)
    expect(log).to match(/"user_token" ?=> ?"\[FILTERED\]"/)
    secrets = [MetaAccessStubs::LOGIN, MetaAccessStubs::USER_TOKEN, MetaAccessStubs::NEW_TOKEN, MetaStubs::PAGE_TOKEN, MetaAccessStubs::APP_SECRET]
    [log, *answers, enqueued_jobs.to_s].each { |text| expect(secrets.select { |secret| text.include?(secret) }).to eq([]) }
    # Meta documents no other place than the address for these.
    addressed = a_request(:any, /graph\.facebook\.com/).with { |request| secrets.any? { |secret| request.uri.to_s.include?(secret) } }
    documented = a_request(:any, %r{/v25\.0/(?:debug_token|oauth/access_token)\?})
    expect(WebMock::RequestRegistry.instance.times_executed(addressed)).to eq(WebMock::RequestRegistry.instance.times_executed(documented))
  end
end
