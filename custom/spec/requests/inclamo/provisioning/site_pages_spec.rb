# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/site_pages')

# The store app hands over the pages of the site of a website's account
# (docs/app-website-account.md, section 10, part 2): every row of its table of
# answers, and what is refused. What becomes of each page is
# spec/lib/inclamo/site_articles_spec.rb's.
RSpec.describe 'The pages of a website from the store app', type: :request do
  include_context 'with app provisioning'
  include SitePages

  let(:account) { account_with_site }

  def titles
    account.articles.order(:id).pluck(:title)
  end

  def events
    Inclamo::ProvisioningEvent.order(:id).pluck(:outcome, :account_id)
  end

  def expect_answer(status, **body)
    expect([response.status, response.parsed_body.symbolize_keys]).to eq([Rack::Utils.status_code(status), body])
    expect(response.headers['X-Inclamo-Provisioning']).to eq('1')
  end

  # Refused, with nothing taken: the wish waits on.
  def expect_invalid(body, code = 'invalid_request')
    hand_over(account, body)
    expect([response.status, response.parsed_body['error']]).to eq([422, code]), "#{response.status} #{response.body} for #{body.to_s.first(300)}"
    expect([account.articles.count, Inclamo::SiteArticle.count, move_of(account).answered_at]).to eq([0, 0, nil])
  end

  describe 'the contract' do
    it 'signs its examples as the app does' do
      SitePages::EXAMPLES.each_value do |example|
        signed = example.slice(:timestamp, :request_id, :path, :body)
        expect(Inclamo::Provisioning::Signature.sign(SitePages::EXAMPLES_SECRET, method: 'PUT', **signed)).to eq(example[:signature])
      end
    end

    it 'takes its example, letter for letter' do
      example = SitePages::EXAMPLES[:site_pages]
      user = create(:user)
      account = create(:account, id: 42)
      create(:account_user, account: account, user: user, role: :administrator)
      Inclamo::WebsiteAccount.create!(account: account, user: user, made_via: 'operator', language: 'en')
      Inclamo::SiteMove.of(account).ask(user, Time.utc(2027, 1, 15, 10))

      travel_to(Time.utc(2027, 1, 15, 10, 3)) do
        with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: SitePages::EXAMPLES_SECRET) do
          put example[:path], params: example[:body],
                              headers: { 'CONTENT_TYPE' => 'application/json', 'X-Inclamo-Timestamp' => example[:timestamp].to_s,
                                         'X-Inclamo-Request-Id' => example[:request_id], 'X-Inclamo-Signature' => example[:signature] }
        end
      end

      expect_answer(:ok, contract: 2, account_id: 42, outcome: 'taken')
      expect(account.articles.sole).to have_attributes(title: 'Delivery', content: "## When\n\nWe deliver on weekdays.", status: 'published')
      expect(move_of(account)).to have_attributes(left_out: [{ 'ref' => '/terms', 'title' => 'Terms', 'reason' => 'too_long' }], left_out_count: 1)
    end
  end

  describe 'an answer with pages' do
    it 'is taken: the articles are made, and what came of it is written down' do
      left_out = [{ ref: '/terms', title: 'Terms', reason: 'too_long' }, { ref: '/map', reason: 'no_text' }]

      hand_over(account, answer(account, [page('/a'), page('/b')], left_out: left_out, left_out_count: 120))

      expect_answer(:ok, contract: 2, account_id: account.id, outcome: 'taken')
      expect(titles).to eq(['Title of /a', 'Title of /b'])
      expect(move_of(account)).to have_attributes(outcome: 'read', site_host: 'example.com', counts: { 'made' => 2 }, reason: nil, leads_to: nil,
                                                  left_out: left_out.map(&:stringify_keys), left_out_count: 120, answered_at: be_present)
      expect(events).to eq([['site_pages_taken', account.id]])
    end

    it 'changes nothing the second time, under the same request id or a new one' do
      body = answer(account, [page('/a')])
      id = SecureRandom.uuid
      hand_over(account, body, request_id: id)
      first = response.body
      account.articles.sole.destroy!

      hand_over(account, body, request_id: id)
      expect(response.body).to eq(first)
      hand_over(account, answer(account, [page('/a'), page('/b')]))
      expect_answer(:ok, contract: 2, account_id: account.id, outcome: 'existed')

      expect(titles).to eq([])
      expect(move_of(account).counts).to eq('made' => 1)
      expect(events.map(&:first)).to eq(%w[site_pages_taken site_pages_taken site_pages_existed])
    end

    it 'leaves the result of the last move behind when the next is answered' do
      hand_over(account, answer(account, [page('/a')], left_out: [{ ref: '/b', reason: 'no_text' }], left_out_count: 1))
      wish_again(account)
      hand_over(account, unreadable(account, 'moved', leads_to: 'shop.example.com'))

      expect(move_of(account)).to have_attributes(outcome: 'unreadable', counts: {}, left_out: [], left_out_count: 0, leads_to: 'shop.example.com')
      expect(titles).to eq(['Title of /a'])
    end
  end

  describe 'an answer without pages' do
    it 'writes down why, for each reason of the contract, and makes nothing' do
      %w[moved refused forbidden not_found no_text too_long no_address no_answer].each do |reason|
        wish_again(account)
        with = reason == 'moved' ? { leads_to: 'shop.example.com' } : {}
        with[:site_url] = nil if reason == 'no_address'
        hand_over(account, unreadable(account, reason, **with))

        expect_answer(:ok, contract: 2, account_id: account.id, outcome: 'taken')
        expect(move_of(account)).to have_attributes(outcome: 'unreadable', reason: reason, leads_to: with[:leads_to],
                                                    site_host: reason == 'no_address' ? nil : 'example.com', answered_at: be_present)
      end
      expect(titles).to eq([])
      expect(events.map(&:first).uniq).to eq(['site_pages_unreadable'])
    end
  end

  describe 'a wish that is not open' do
    it 'is refused when a later one was made' do
      late = answer(account, [page('/a')])
      wish_again(account)

      hand_over(account, late)

      expect_answer(:conflict, error: 'move_superseded')
      expect([titles, move_of(account).answered_at]).to eq([[], nil])
      expect(events).to eq([['site_pages_refused', account.id]])
    end

    it 'is refused when there was none' do
      body = answer(account, [page('/a')])
      Inclamo::SiteMove.delete_all

      [body, body.merge(move_site: '1970-01-01T00:00:00Z')].each do |late|
        hand_over(account, late)
        expect_answer(:conflict, error: 'move_superseded')
      end
      expect(titles).to eq([])
    end

    it 'is known to the second, in whatever zone it is written' do
      body = answer(account, [page('/a')], move_site: move_of(account).asked_at.in_time_zone('Europe/Kyiv').iso8601(3))

      hand_over(account, body)

      expect(response.parsed_body['outcome']).to eq('taken')
    end
  end

  describe 'an account that cannot take it' do
    it 'is none of a store, none made by hand and none that is gone' do
      body = answer(account, [page('/a')])
      by_hand = create(:account)
      provision
      store = provisioned.account

      [by_hand, store].each { |other| hand_over(other, body) && expect_answer(:not_found, error: 'no_account') }
      hand_over(9_999_999_999, body)
      expect_answer(:not_found, error: 'no_account')

      expect(Article.count).to eq(0)
      expect(events.last(3)).to eq([['site_pages_refused', by_hand.id], ['site_pages_refused', store.id], ['site_pages_refused', nil]])
    end

    it 'waits while it is suspended, and takes it after' do
      body = answer(account, [page('/a')])
      account.suspended!

      hand_over(account, body)
      expect_answer(:conflict, error: 'account_suspended')
      expect([titles, move_of(account).answered_at]).to eq([[], nil])

      account.active!
      hand_over(account, body)
      expect(titles).to eq(['Title of /a'])
    end
  end

  describe 'a body that is not as the contract says' do
    it 'is refused whole for one page that does not fit an article' do
      good = page('/good')
      [page('/a', 'T', 'x' * 20_001), page('/a', 'T' * 256), page('/a', ' '), page('/a', 'T', ''), page('/a', "T\0"), page('a'), page(''),
       page("/#{'a' * 1000}"), page('/a', nil), page('/a', 'T', 5), { ref: '/a' }, '/a', nil].each do |bad|
        expect_invalid(answer(account, [good, bad]))
      end
    end

    it 'is refused for no page, for 51, and for two of one address' do
      [[], Array.new(51) { |number| page("/#{number}") }, [page('/a'), page('/a')], nil, 'pages'].each do |pages|
        expect_invalid(answer(account, pages))
      end
      hand_over(account, answer(account, Array.new(50) { |number| page("/#{number}") }))
      expect(titles.size).to eq(50)
    end

    it 'is refused for an address that is none, and for a wish that is no moment' do
      ['http://example.com', 'example.com', '', nil, 5].each { |url| expect_invalid(answer(account, [page('/a')], site_url: url)) }
      ['2027-01-15T10:00:00', '2027-01-15', 'soon', nil, 1_800_000_000].each do |moment|
        expect_invalid(answer(account, [page('/a')], move_site: moment))
      end
    end

    it 'is refused for an outcome or a reason the contract does not have' do
      expect_invalid(answer(account, [page('/a')], outcome: 'half'))
      expect_invalid(answer(account, [page('/a')], outcome: nil))
      expect_invalid(unreadable(account, 'tired'))
      expect_invalid(unreadable(account, nil))
      expect_invalid(unreadable(account, 'moved'))
      expect_invalid(unreadable(account, 'moved', leads_to: 'https://shop.example.com/'))
    end

    it 'is refused for another version and for what is no object' do
      [answer(account, [page('/a')], contract: 1), answer(account, [page('/a')], contract: nil), '[]', 'not JSON', ''].each do |body|
        expect_invalid(body, 'contract_unsupported')
      end
      expect(events.map(&:first).uniq).to eq(['site_pages_refused'])
    end

    # The list only tells the person; a mistake in it costs nobody the articles.
    it 'is taken when only the list of what was left out does not read' do
      left_out = [{ ref: '/a', reason: 'no_text' }, { ref: '/b', reason: 'tired' }, { reason: 'no_text' }, 'x', nil,
                  { ref: '/c', title: 'T' * 256, reason: 'no_text' }]
      hand_over(account, answer(account, [page('/a')], left_out: left_out, left_out_count: 'many'))
      expect(response.parsed_body['outcome']).to eq('taken')
      expect(move_of(account)).to have_attributes(left_out: [{ 'ref' => '/a', 'reason' => 'no_text' }], left_out_count: 1)

      many = Array.new(101) { |number| { ref: "/#{number}", reason: 'too_many' } }
      [['not a list', -5, 0], [many, 300, 100], [nil, nil, 0]].each do |list, count, kept|
        wish_again(account)
        hand_over(account, answer(account, [page('/a')], left_out: list, left_out_count: count))
        expect(response.parsed_body['outcome']).to eq('taken')
        expect(move_of(account)).to have_attributes(left_out: have_attributes(size: kept), left_out_count: [count.to_i, 0].max)
      end
    end
  end

  describe 'who is asking' do
    it 'is the store app alone: a wrong signature, another account\'s or an old one is answered as at the other addresses' do
      body = answer(account, [page('/a')])
      hand_over(account, body, secret: 'another-secret-0123456789abcdef-0123456789abcdef')
      expect_answer(:unauthorized, error: 'unauthorized')
      hand_over(account, body, signed_as: ['PUT', site_pages_path(account.id + 1)])
      expect_answer(:unauthorized, error: 'unauthorized')
      hand_over(account, body, timestamp: 10.minutes.ago.to_i)
      expect_answer(:unauthorized, error: 'unauthorized')

      expect(titles).to eq([])
      expect(events).to eq([['refused', account.id]] * 3)
    end

    it 'finds no address on an installation without the secret' do
      with_modified_env INCLAMO_APP_PROVISIONING_SECRET: nil do
        Rails.application.reload_routes!
        hand_over(account, answer(account, [page('/a')]))
        expect(response).to have_http_status(:not_found)
      end
    end

    # The address is the account's number as the helpdesk writes it, and the one
    # method the contract has for it.
    it 'finds no other address or method there' do
      body = answer(account, [page('/a')])
      ["/inclamo/provisioning/accounts/0#{account.id}/site-pages", "/inclamo/provisioning/accounts/#{account.id}x/site-pages"].each do |path|
        provisioning_call(:put, path: path, body: body)
        expect_answer(:unauthorized, error: 'unauthorized')
      end
      ["/inclamo/provisioning/accounts/#{account.id}", "/inclamo/provisioning/accounts/#{account.id}/other"].each do |path|
        provisioning_call(:put, path: path, body: body)
        expect(response).to have_http_status(:not_found)
      end
      provisioning_call(:get, path: site_pages_path(account.id))
      expect(response).to have_http_status(:not_found)
      expect(titles).to eq([])
    end
  end

  describe 'the length of a body' do
    # JSON may have spaces after it, which makes any length of one answer.
    def of_length(body, length)
      JSON.generate(body).then { |text| text + (' ' * (length - text.bytesize)) }
    end

    it 'may be 512 KiB and not a byte more, and a store\'s 64 KiB as before' do
      body = answer(account, [page('/a')])
      hand_over(account, of_length(body, (512 * 1024) + 1))
      expect_answer(:unauthorized, error: 'unauthorized')
      expect(titles).to eq([])

      hand_over(account, of_length(body, 512 * 1024))
      expect(response.parsed_body['outcome']).to eq('taken')

      provision(body: of_length(provisioning_body, (64 * 1024) + 1))
      expect_answer(:unauthorized, error: 'unauthorized')
      provision(body: of_length(provisioning_body, 64 * 1024))
      expect(response).to have_http_status(:created)
    end

    it 'is enough for the longest pages in a language of two bytes a letter' do
      pages = Array.new(12) { |number| page("/#{number}", 'ж' * 255, 'ї' * 20_000) }

      hand_over(account, answer(account, pages))

      expect(response.parsed_body['outcome']).to eq('taken')
      expect(titles.size).to eq(12)
    end
  end

  it 'leaves no word of a page, no name of the site and no person in the log' do
    body = answer(account, [page('/secret-path', 'Secret title', 'Secret words')], left_out: [{ ref: '/hidden', reason: 'no_text' }])
    text = logged { hand_over(account, body) }

    expect(text).to include("[inclamo website accounts] account #{account.id}, site pages: 1 made, 1 left out")
    ['secret', 'hidden', 'example.com', 'person-'].each { |word| expect(text.downcase).not_to include(word) }
  end

  def logged
    io = StringIO.new
    logger = ActiveSupport::Logger.new(io)
    logger.level = :info
    Rails.logger.broadcast_to(logger)
    yield
    io.string
  ensure
    Rails.logger.stop_broadcasting_to(logger)
  end
end
