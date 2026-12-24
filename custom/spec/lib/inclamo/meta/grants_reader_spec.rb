# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_access_stubs')

# What Meta allows for the comments of a source, from Meta's own answer about
# the token of its Page (Grants, CommentAccess).
RSpec.describe Inclamo::Meta::GrantsReader do
  let(:account) { create(:account) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID) }
  let(:both_ok) { { 'facebook' => ['ok', [], true, true], 'instagram' => ['ok', [], true, true] } }

  before { use_facebook_app }

  # { network => [status, missing, receive, answer] }
  def access(**)
    given(**).transform_values { |access| access.to_a.first(4) }
  end

  # { network => CommentAccess }
  def given(**)
    grants = described_class.read([inbox.channel], **).fetch(inbox.channel.id)
    Inclamo::Meta::Source.of(inbox).to_h { |source| [source.network, Inclamo::Meta::CommentAccess.of(source, grants)] }
  end

  def without(*permissions)
    MetaAccessStubs::ALL_PERMISSIONS - permissions
  end

  it "asks with the app's own token in a header, and has both sources of a Page from one answer" do
    stub_grants(answer: meta_fixture('page_token'))

    expect(access).to eq(both_ok)
    app_token = "#{MetaAccessStubs::APP_ID}|#{MetaAccessStubs::APP_SECRET}"
    expect(grants_calls.with(headers: { 'Authorization' => "Bearer #{app_token}" })).to have_been_made.once
    expect(a_request(:any, /graph\.facebook\.com/)).to have_been_made.once
  end

  it 'takes a permission given for the Page or for its Instagram account, and not one given for others' do
    stub_grants(targets: { 'pages_read_user_content' => [MetaStubs::PAGE_ID.to_i], 'instagram_manage_comments' => [MetaStubs::INSTAGRAM_ID],
                           'instagram_basic' => [MetaStubs::PAGE_ID] })
    expect(access).to eq(both_ok)

    stub_grants(targets: { 'pages_read_user_content' => ['100000000000009'], 'instagram_manage_comments' => %w[17840000000000009 100000000000009] })
    expect(access(fresh: true)).to eq(
      'facebook' => ['permission', ['pages_read_user_content'], false, false],
      'instagram' => ['permission', ['instagram_manage_comments'], false, false]
    )

    stub_grants(targets: { 'pages_manage_engagement' => [] })
    expect(access(fresh: true)).to include('facebook' => ['permission', ['pages_manage_engagement'], true, false])
  end

  # Chatwoot stores whatever token it is given for a Page.
  it 'takes the token of another Page for none at all' do
    stub_grants(answer: token_answer(profile_id: '100000000000002'))

    expect(access).to eq('facebook' => ['reconnect', [], false, false], 'instagram' => ['reconnect', [], false, false])
  end

  # Meta names no Page for one, and no targets when the login was for all Pages.
  it "takes a person's token for none either" do
    answer = token_answer(type: 'USER')
    answer[:data].delete('profile_id')
    stub_grants(answer: answer)

    expect(access.transform_values(&:first)).to eq('facebook' => 'reconnect', 'instagram' => 'reconnect')
  end

  it 'takes the token at its word when Meta does not name its Page' do
    answer = token_answer
    answer[:data].delete('profile_id')
    stub_grants(answer: answer)

    expect(access).to eq(both_ok)
  end

  it 'says whether the private messages still have what they need' do
    {
      MetaAccessStubs::MESSAGING_PERMISSIONS => [true, true], without('pages_messaging') => [false, true],
      without('instagram_manage_messages') => [true, false], without('pages_manage_metadata') => [false, false]
    }.each do |scopes, said|
      stub_grants(scopes: scopes)
      expect(given(fresh: true).values.map(&:private_messages)).to eq(said)
    end

    stub_grants(answer: meta_fixture('page_token_dead'))
    expect(given(fresh: true).values.map(&:private_messages)).to eq([false, false])
    stub_grants(answer: meta_error(2), status: 500)
    expect(given(fresh: true).values.map(&:private_messages)).to eq([nil, nil])
  end

  it 'takes a permission named twice as given for all that either names' do
    answer = token_answer
    answer[:data]['granular_scopes'] = [{ scope: 'instagram_basic', target_ids: ['1'] },
                                        { scope: 'instagram_basic', target_ids: [MetaStubs::INSTAGRAM_ID] },
                                        { scope: 'pages_read_engagement', target_ids: ['1'] }, { scope: 'pages_read_engagement' }]
    stub_grants(answer: answer)

    expect(access).to eq(both_ok)
  end

  it 'names what one permission taken back ends, for the source it is about' do
    {
      'instagram_manage_comments' => { 'instagram' => ['permission', ['instagram_manage_comments'], false, false] },
      'pages_read_user_content' => { 'facebook' => ['permission', ['pages_read_user_content'], false, false] },
      'pages_manage_engagement' => { 'facebook' => ['permission', ['pages_manage_engagement'], true, false] },
      'pages_manage_metadata' => { 'facebook' => ['permission', ['pages_manage_metadata'], false, true],
                                   'instagram' => ['permission', ['pages_manage_metadata'], false, true] },
      'pages_messaging' => {}
    }.each do |permission, changed|
      stub_grants(scopes: without(permission))

      expect(access(fresh: true)).to eq(both_ok.merge(changed))
    end
  end

  it 'names everything a connection made before comments lacks' do
    stub_grants(scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)

    expect(access).to eq('facebook' => ['permission', %w[pages_read_user_content pages_manage_engagement], false, false],
                         'instagram' => ['permission', ['instagram_manage_comments'], false, false])
  end

  it 'asks for a new login when Meta says that the token is no longer good' do
    stub_grants(answer: meta_fixture('page_token_dead'))

    expect(access).to eq('facebook' => ['reconnect', [], false, false], 'instagram' => ['reconnect', [], false, false])
  end

  it "asks for one for Instagram alone when the access to a person's data has ended" do
    stub_grants(data_access_expires_at: 1.hour.ago.to_i)
    expect(access).to eq(both_ok.merge('instagram' => ['reconnect', [], false, false]))

    stub_grants(data_access_expires_at: 1.hour.from_now.to_i)
    expect(access(fresh: true)).to eq(both_ok)
  end

  describe 'when Meta does not say' do
    let(:unavailable) { { 'facebook' => ['unavailable', [], nil, nil], 'instagram' => ['unavailable', [], nil, nil] } }

    it "takes the refusal of the question itself, the code of a dead token too, for no answer about the Page's token" do
      stub_grants(answer: meta_error(190), status: 401)

      expect(access).to eq(unavailable)
    end

    it 'takes a failure and an answer of another shape for no answer either' do
      shapeless = [{}, { data: [] }, { data: {} }, { data: { is_valid: nil } }].map { |answer| [200, answer] }
      [[500, meta_error(1)], [400, meta_error(100)], *shapeless].each do |status, answer|
        stub_grants(answer: answer, status: status)
        expect(access(fresh: true)).to eq(unavailable)
      end

      stub_request(:get, %r{/debug_token}).to_timeout
      expect(access(fresh: true)).to eq(unavailable)
    end

    it 'says that Meta wants fewer calls' do
      stub_grants(answer: meta_error(4), status: 403)

      expect(access).to eq('facebook' => ['rate_limited', [], nil, nil], 'instagram' => ['rate_limited', [], nil, nil])
    end

    it 'asks nothing without a Facebook app, or with a part of one' do
      [{ id: nil }, { secret: nil }].each do |part|
        use_facebook_app(**part)
        expect(access(fresh: true)).to eq(unavailable)
      end

      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end
  end

  describe 'several Pages' do
    let!(:other) { create_page_inbox(account, page_id: '100000000000002', token: 'other-token-for-specs', name: 'Example Sandals') }
    let(:channels) { [inbox, other].map(&:channel) }

    it 'are each asked about with their own token, and one that fails says nothing of the rest' do
      stub_grants(answer: meta_error(2), status: 500)
      stub_grants('other-token-for-specs', profile_id: other.channel.page_id)

      read = described_class.read(channels)

      expect(read.transform_values(&:status)).to eq(inbox.channel.id => 'unavailable', other.channel.id => 'ok')
    end

    it 'are asked about at the same time' do
      waiting = Queue.new
      together = lambda do |request|
        waiting << true
        page_id = request.uri.query_values['input_token'] == MetaStubs::PAGE_TOKEN ? MetaStubs::PAGE_ID : other.channel.page_id
        # Meta answers the first only once it has been asked about the second.
        Timeout.timeout(5) { sleep(0.01) until waiting.size == 2 }
        { status: 200, body: token_answer(profile_id: page_id).to_json }
      end
      stub_request(:get, %r{/debug_token}).to_return(together)

      expect(described_class.read(channels).values.map(&:status)).to eq(%w[ok ok])
    end

    it 'are left unanswered when the time for all of them has passed, and none is asked about after it' do
      deadline = Inclamo::Meta::Deadline.new(0)

      expect(described_class.read(channels, deadline: deadline).values.map(&:status)).to eq(%w[unavailable unavailable])
      expect(a_request(:any, /graph\.facebook\.com/)).not_to have_been_made
    end
  end

  describe 'the memory' do
    it 'holds an answer for a minute, a fresh question goes past it and renews it' do
      stub_grants
      2.times { access }
      expect(grants_calls).to have_been_made.once

      stub_grants(answer: meta_fixture('page_token_dead'))
      expect(access).to eq(both_ok)
      expect(access(fresh: true)['facebook'].first).to eq('reconnect')
      expect(access['facebook'].first).to eq('reconnect')
      expect(grants_calls).to have_been_made.twice
    end

    it 'keeps what the permissions were given for' do
      stub_grants(targets: { 'instagram_basic' => ['1'] }, data_access_expires_at: 1.hour.from_now.to_i)
      asked = access

      expect(asked['instagram']).to eq(['permission', ['instagram_basic'], false, false])
      expect(access).to eq(asked)
      travel_to(2.hours.from_now) { expect(access['instagram'].first).to eq('reconnect') }
    end

    it 'is of one token, and holds none' do
      stub_grants
      stub_grants('renewed-token-for-specs', scopes: MetaAccessStubs::MESSAGING_PERMISSIONS)
      access
      inbox.channel.update!(page_access_token: 'renewed-token-for-specs')

      expect(access['facebook'].first).to eq('permission')
      kept = Redis::Alfred.with do |redis|
        redis.keys("inclamo:meta:grants:#{inbox.channel.id}:*").map { |key| [key, redis.ttl(key), redis.get(key)] }
      end
      expect(kept.size).to eq(2)
      expect(kept.pluck(1)).to all(be_between(1, 60))
      expect(kept.to_s).not_to match(/token-for-specs|#{MetaAccessStubs::APP_SECRET}/)
    end

    it 'holds a failure for a shorter time' do
      stub_grants(answer: meta_error(2), status: 500)
      access

      ttl = Redis::Alfred.with { |redis| redis.keys("inclamo:meta:grants:#{inbox.channel.id}:*").map { |key| redis.ttl(key) } }
      expect(ttl).to contain_exactly(be_between(1, 15))
    end
  end

  it 'logs why Meta did not say, and no token' do
    stub_grants(answer: meta_error(190), status: 401)

    log = everything_logged { access }

    expect(log).to include('Meta: reconnect 190')
    expect(log).not_to match(/token-for-specs|#{MetaAccessStubs::APP_SECRET}/)
  end
end
