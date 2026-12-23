# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe 'Inclamo published posts and Reels API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Oleh') }
  let(:administrator) { create(:user, account: account, role: :administrator) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent]) }
  let(:url) { "/api/v1/accounts/#{account.id}/inclamo/meta/publications" }
  let(:page) { "facebook:#{MetaStubs::PAGE_ID}" }

  before do
    stub_example_page
    stub_example_instagram
  end

  def gallery(as: agent, **params)
    get url, params: params, headers: as.create_new_auth_token
    response.parsed_body
  end

  def more(as: agent, **body)
    post "#{url}/more", params: body, headers: as.create_new_auth_token, as: :json
    response.parsed_body
  end

  it 'answers the publications, how each source was read, the state of the catalogue and the time' do
    binding = bind_publication(account, '100000000000001_1001', url: 'https://shop.example.com/', updated_by: agent)

    given = gallery

    expect(response).to have_http_status(:ok)
    expect(given.keys).to match_array(%w[publications page sources catalogue checked_at])
    expect(given['publications'].size).to eq(11)
    first = given['publications'].first
    expect(first.except('ref')).to eq(
      'id' => '100000000000001_1001', 'source' => page, 'network' => 'facebook', 'type' => 'post', 'caption' => 'Winter boots are back',
      'account_name' => 'Example Boots', 'permalink' => 'https://www.facebook.com/100000000000001/posts/1001',
      'preview_url' => 'https://scontent.example.com/boots.jpg', 'published_at' => '2026-12-20T10:00:00Z', 'bindable' => true,
      'binding' => { 'revision' => 1, 'product' => nil, 'url' => 'https://shop.example.com/', 'updated_at' => binding.updated_at.iso8601(6),
                     'updated_by' => { 'id' => agent.id, 'name' => 'Oleh' } }
    )
    expect(first['ref']).to be_present
    expect(given['page']).to eq('has_more' => false, 'cursor' => nil, 'searched_to' => nil)
    expect(given['sources']).to eq([
                                     { 'id' => page, 'network' => 'facebook', 'inbox_id' => inbox.id, 'name' => 'Example Boots', 'status' => 'ok', 'missing' => [] },
                                     { 'id' => "instagram:#{MetaStubs::INSTAGRAM_ID}", 'network' => 'instagram', 'inbox_id' => inbox.id,
                                       'name' => 'Example Boots', 'status' => 'ok', 'missing' => [] }
                                   ])
    expect(given['catalogue']).to eq('available' => false, 'error' => 'not_connected', 'missing_scopes' => [])
    expect(Time.iso8601(given['checked_at'])).to be_between(1.minute.ago, Time.current)
  end

  it 'reads the chosen source alone and lists the others' do
    given = gallery(source: "instagram:#{MetaStubs::INSTAGRAM_ID}")

    expect(given['publications'].pluck('network').uniq).to eq(['instagram'])
    expect(given['sources'].pluck('status')).to eq([nil, 'ok'])
    expect(a_request(:get, %r{/#{MetaStubs::PAGE_ID}/})).not_to have_been_made
  end

  it 'takes the filter and the text' do
    bind_publication(account, '100000000000001_1003', url: 'https://shop.example.com/')

    expect(gallery(binding: 'link')['publications'].pluck('id')).to eq(['100000000000001_1003'])
    expect(gallery(binding: 'unbound', query: 'BOOTS')['publications'].pluck('id')).to eq(%w[100000000000001_1001 17900000000000001])
  end

  it 'goes on with its cursor, and asks Meta afresh when told to' do
    stub_meta("#{MetaStubs::PAGE_ID}/published_posts", meta_posts(1..30, newest: Time.utc(2026, 12, 25)))
    first = gallery(source: page)

    expect(first['publications'].size).to eq(24)
    expect(first['page']).to include('has_more' => true, 'searched_to' => nil)
    second = more(source: page, cursor: first['page']['cursor'])
    expect(second['publications'].pluck('id') & first['publications'].pluck('id')).to eq([])
    expect(second['publications'].size).to eq(9)
    expect(meta_calls).to have_been_made.times(2)

    gallery(source: page, fresh: '1')
    expect(meta_calls).to have_been_made.times(4)
  end

  it 'refuses a filter it does not have and a cursor it did not make' do
    expect(gallery(binding: 'scheduled')).to include('error' => 'invalid_filter', 'message' => a_string_including('Choose one of the filters'))
    expect(response).to have_http_status(:unprocessable_entity)

    [nil, '', 'nonsense', 'bnVsbA', Base64.urlsafe_encode64('[["facebook:1/posts",5]]')].each do |cursor|
      expect(more(cursor: cursor)).to include('error' => 'invalid_cursor')
      expect(response).to have_http_status(:unprocessable_entity)
    end
    expect(meta_calls).not_to have_been_made
  end

  it 'names what the store connection lacks' do
    connection = create(:inclamo_shopify_connection, account: account)
    expect(gallery['catalogue']).to eq('available' => true, 'error' => nil, 'missing_scopes' => [])

    connection.update!(scopes: %w[read_orders])
    expect(gallery['catalogue']).to eq('available' => false, 'error' => 'missing_scope', 'missing_scopes' => ['read_products'])

    connection.update!(status: 'broken')
    expect(gallery['catalogue']).to include('available' => false, 'error' => 'connection_broken')
  end

  describe 'access' do
    let(:stranger) { create(:user, account: account, role: :agent) }

    it 'is limited to the inboxes of the member' do
      expect(gallery(as: stranger)).to include('publications' => [], 'sources' => [], 'page' => { 'has_more' => false, 'cursor' => nil, 'searched_to' => nil })
      expect(response).to have_http_status(:ok)
      expect(meta_calls).not_to have_been_made

      expect(gallery(as: administrator)['sources'].size).to eq(2)
    end

    it 'answers the same for a source that is not theirs and one that does not exist' do
      other = create(:account)
      create_page_inbox(other, page_id: '100000000000002')

      answers = [[stranger, page], [administrator, 'facebook:100000000000002'], [administrator, 'facebook:1'], [administrator, 'nonsense']].map do |user, source|
        [gallery(as: user, source: source), response.status]
      end

      expect(answers.uniq).to eq([[{ 'error' => 'source_not_found', 'message' => 'This Page or Instagram account is not available to you.' }, 404]])
      expect(meta_calls).not_to have_been_made
    end

    it 'ends with the membership of the inbox, also in the middle of the list' do
      stub_meta("#{MetaStubs::PAGE_ID}/published_posts", meta_posts(1..30, newest: Time.utc(2026, 12, 25)))
      cursor = gallery['page']['cursor']
      InboxMember.where(user: agent).destroy_all

      expect(more(cursor: cursor)).to include('publications' => [], 'sources' => [])
      more(cursor: cursor, source: page)
      expect(response).to have_http_status(:not_found)
    end

    it 'is closed to a removed member, another account and the signed out' do
      AccountUser.find_by!(account: account, user: agent).destroy!
      gallery
      expect(response).to have_http_status(:unauthorized)

      gallery(as: create(:user, account: create(:account), role: :administrator))
      expect(response).to have_http_status(:unauthorized)

      get url
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe 'partial access' do
    let!(:other) { create_page_inbox(account, page_id: '100000000000002', name: 'Example Sandals', token: 'other-token-for-specs', members: [agent]) }

    it 'shows what the working source has and what the other one needs' do
      stub_meta_error('100000000000002/published_posts', 190, subcode: 463)
      stub_meta_error('100000000000002/video_reels', 190, subcode: 463)

      given = gallery

      expect(response).to have_http_status(:ok)
      expect(given['publications'].size).to eq(11)
      expect(given['sources'].last).to eq('id' => 'facebook:100000000000002', 'network' => 'facebook', 'inbox_id' => other.id,
                                          'name' => 'Example Sandals', 'status' => 'reconnect', 'missing' => ['reels'])
      expect(response.body).not_to include('Refused for specs')
    end
  end

  describe 'the Page token' do
    it 'is in no address, answer, log, cursor or memory' do
      stub_meta("#{MetaStubs::PAGE_ID}/published_posts", meta_posts(1..30, newest: Time.utc(2026, 12, 25), after: 'POSTS2'))
      stub_meta_error("#{MetaStubs::PAGE_ID}/video_reels", 10)
      log = StringIO.new
      logger = Logger.new(log)
      Rails.logger.broadcast_to(logger)

      given = gallery(source: page)

      Rails.logger.stop_broadcasting_to(logger)
      expect(log.string).to include('was not read').and include('publications')
      kept = Redis::Alfred.with { |redis| redis.keys('inclamo:meta:*').map { |key| [key, redis.get(key)].join } }
      expect(kept).not_to be_empty
      [response.body, log.string, Base64.urlsafe_decode64(given['page']['cursor']), *kept].each { |text| expect(text).not_to include(MetaStubs::PAGE_TOKEN) }
      expect(meta_calls.with { |request| request.uri.to_s.include?(MetaStubs::PAGE_TOKEN) }).not_to have_been_made
      expect(meta_calls.with(headers: { 'Authorization' => "Bearer #{MetaStubs::PAGE_TOKEN}" })).to have_been_made.twice
    end
  end

  it 'only reads: no import, no job, no event, nothing but GET' do
    headers = agent.create_new_auth_token
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    stored = -> { [Conversation, Message, Contact, ReportingEvent, Inclamo::MetaPostBinding].map(&:count) }

    expect { expect { get url, headers: headers }.not_to(change { stored.call }) }.not_to have_enqueued_job

    expect(response).to have_http_status(:ok)
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
    expect(WebMock::RequestRegistry.instance.requested_signatures.hash.keys.map(&:method).uniq).to eq([:get])
  end
end
