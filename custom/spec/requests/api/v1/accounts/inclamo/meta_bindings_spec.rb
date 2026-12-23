# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')
require Rails.root.join('custom/spec/support/shopify_stubs')

RSpec.describe 'Inclamo publication bindings API', type: :request do
  let(:account) { create(:account) }
  let(:agent) { create(:user, account: account, role: :agent, display_name: 'Oleh') }
  let(:colleague) { create(:user, account: account, role: :agent, display_name: 'Maya') }
  let(:stranger) { create(:user, account: account, role: :agent) }
  let!(:inbox) { create_page_inbox(account, instagram_id: MetaStubs::INSTAGRAM_ID, members: [agent, colleague]) }
  let(:base) { "/api/v1/accounts/#{account.id}/inclamo/meta" }
  let(:publication) { publication_ref(account, '100000000000001_1001') }
  let(:boot) { 'gid://shopify/Product/501' }
  let(:link) { 'https://shop.example.com/boots' }

  def connect_store(**facts)
    stub_shopify_fixture(:products_by_ids, 'products_by_ids')
    create(:inclamo_shopify_connection, account: account, **facts)
  end

  def save(as: agent, ref: publication, **choice)
    put "#{base}/binding", params: { publication: ref, **choice }, headers: as.create_new_auth_token, as: :json
    response.parsed_body
  end

  def clear(revision, as: agent, ref: publication)
    delete "#{base}/binding?#{{ publication: ref, revision: revision }.to_query}", headers: as.create_new_auth_token
    response.parsed_body
  end

  def read(as: agent, ref: publication)
    get "#{base}/binding", params: { publication: ref }, headers: as.create_new_auth_token
    response.parsed_body
  end

  def refusal(answer)
    [answer['error'], response.status]
  end

  def stored
    Inclamo::MetaPostBinding.order(:id).map { |one| [one.publication_id, one.product_gid, one.url, one.revision] }
  end

  describe 'choosing' do
    it 'saves a product of the connected store, which every member of the inbox then sees' do
      connect_store

      saved = save(revision: 0, product_id: boot)

      expect(response).to have_http_status(:ok)
      expect(saved['binding']).to include('revision' => 1, 'url' => nil, 'updated_by' => { 'id' => agent.id, 'name' => 'Oleh' })
      expect(saved['binding']['product']).to eq('id' => boot, 'title' => 'Winter boot', 'state' => 'active',
                                                'image_url' => 'https://cdn.shopify.com/s/files/1/0001/files/winter-boot.jpg',
                                                'online_store_url' => 'https://shop.example.com/products/winter-boot')
      expect(read(as: colleague)).to eq(saved)
    end

    it 'takes the ref the gallery gave' do
      stub_example_page
      stub_example_instagram
      get "#{base}/publications", headers: agent.create_new_auth_token
      listed = response.parsed_body['publications'].find { |one| one['id'] == '17900000000000004' }

      save(ref: listed['ref'], revision: 0, url: link)

      expect(Inclamo::MetaPostBinding.sole).to have_attributes(account_id: account.id, network: 'instagram', source_id: MetaStubs::INSTAGRAM_ID,
                                                              publication_id: '17900000000000004', url: link)
    end

    it 'saves a link without any store, in the form browsers send' do
      expect(save(revision: 0, url: 'https://магазин.укр/чоботи')['binding']).to include(
        'revision' => 1, 'product' => nil, 'url' => 'https://xn--80aairftm.xn--j1amh/%D1%87%D0%BE%D0%B1%D0%BE%D1%82%D0%B8'
      )
      expect(WebMock).not_to have_requested(:any, /xn--80aairftm/)
    end

    it 'replaces a product with a link and a link with a product' do
      connect_store
      save(revision: 0, product_id: boot)

      expect(save(as: colleague, revision: 1, url: link)['binding']).to include('revision' => 2, 'product' => nil, 'url' => link,
                                                                                'updated_by' => { 'id' => colleague.id, 'name' => 'Maya' })
      expect(save(revision: 2, product_id: boot)['binding']).to include('revision' => 3, 'url' => nil, 'product' => a_hash_including('id' => boot))
    end

    it 'leaves the choice that is there already, without asking the store' do
      connect_store
      save(revision: 0, product_id: boot)
      calls = a_request(:post, shopify_graphql_url)
      expect(calls).to have_been_made.once

      expect(save(as: colleague, revision: 1, product_id: boot)['binding']).to include('revision' => 1, 'updated_by' => a_hash_including('id' => agent.id))
      expect(response).to have_http_status(:ok)
      expect(calls).to have_been_made.once
    end

    it 'keeps the publications apart: another one of the source stays unbound' do
      save(revision: 0, url: link)

      expect(read(ref: publication_ref(account, '100000000000001_1003'))['binding'])
        .to eq('revision' => 0, 'product' => nil, 'url' => nil, 'updated_at' => nil, 'updated_by' => nil)
    end
  end

  describe 'clearing' do
    it 'empties the choice and keeps its revision' do
      save(revision: 0, url: link)

      expect(clear(1)['binding']).to include('revision' => 2, 'product' => nil, 'url' => nil, 'updated_by' => a_hash_including('id' => agent.id))
      expect(response).to have_http_status(:ok)
      expect(clear(2)['binding']).to include('revision' => 2)
      expect(stored).to eq([['100000000000001_1001', nil, nil, 2]])
    end

    it 'does nothing where nothing was chosen' do
      expect(clear(0)['binding']).to include('revision' => 0)
      expect(response).to have_http_status(:ok)
      expect(stored).to eq([])
    end
  end

  describe 'a choice changed by someone else' do
    before do
      connect_store
      save(revision: 0, product_id: boot)
      save(as: colleague, revision: 1, url: link)
    end

    it 'is not written over; the answer says what it is now' do
      expect(save(revision: 1, product_id: 'gid://shopify/Product/502')).to eq(
        'error' => 'binding_conflict',
        'message' => 'Someone else changed the choice for this publication. Nothing was saved; check the current choice.',
        'binding' => read['binding']
      )
      expect(refusal(save(revision: 1, url: 'https://other.example.com/'))).to eq(['binding_conflict', 409])
      expect(refusal(save(revision: 0, url: link))).to eq(['binding_conflict', 409])
      expect(refusal(clear(1))).to eq(['binding_conflict', 409])
      expect(stored).to eq([['100000000000001_1001', nil, link, 2]])
      # The store was asked about the first choice only.
      expect(a_request(:post, shopify_graphql_url)).to have_been_made.once
    end

    it 'is not written over either when it changed while the store was asked' do
      stub_request(:post, shopify_graphql_url).to_return do
        Inclamo::MetaPostBinding.sole.update!(url: 'https://newer.example.com/', revision: 3)
        { status: 200, body: { data: shopify_fixture('products_by_ids') }.to_json }
      end
      Redis::Alfred.with { |redis| redis.del(*redis.keys("inclamo:shopify:#{account.id}:product:*")) }

      answer = save(revision: 2, product_id: boot)

      expect(refusal(answer)).to eq(['binding_conflict', 409])
      expect(answer['binding']).to include('url' => 'https://newer.example.com/', 'revision' => 3)
    end

    it 'does not come back after it was cleared' do
      clear(2)

      expect(refusal(save(revision: 2, url: link))).to eq(['binding_conflict', 409])
      expect(refusal(save(revision: 0, url: link))).to eq(['binding_conflict', 409])
    end
  end

  describe 'an invalid choice' do
    before { save(revision: 0, url: link) }

    after { expect(stored).to eq([['100000000000001_1001', nil, link, 1]]) }

    it 'is two choices at once, or none' do
      [{ product_id: boot, url: link }, {}, { product_id: '', url: '' }, { product_id: nil }].each do |choice|
        expect(refusal(save(revision: 1, **choice))).to eq(['one_choice_required', 422])
      end
      expect(response.parsed_body['message']).to eq('Choose a product or enter a link, one of the two.')
    end

    it 'is an address that is not a web address or holds a password' do
      ['shop.example.com', 'ftp://shop.example.com', 'javascript:alert(1)', 'https://', 'https://a b.example.com', 'https://maya:secret@example.com', { a: 1 },
       "https://example.com\u200B", 'https://%FF.example.com/', 'https://example.com%40evil.example.com/', 'https://example.com:99999/'].each do |url|
        expect(refusal(save(revision: 1, url: url))).to eq(['invalid_url', 422]), "took #{url.inspect}"
      end
    end

    it 'is an id that is not of a product; the store is not asked' do
      connect_store

      ['501', 'gid://shopify/ProductVariant/501', "#{boot}\n", "#{boot}/1", 501, [boot], { a: boot }].each do |id|
        expect(refusal(save(revision: 1, product_id: id))).to eq(['invalid_product', 422]), "took #{id.inspect}"
      end
      expect(a_request(:post, shopify_graphql_url)).not_to have_been_made
    end

    it 'is a product the connected store does not have' do
      connect_store

      expect(refusal(save(revision: 1, product_id: 'gid://shopify/Product/504'))).to eq(['product_not_found', 422])
    end

    it 'is an archived product or a gift card' do
      connect_store

      expect(refusal(save(revision: 1, product_id: 'gid://shopify/Product/502'))).to eq(['product_unavailable', 422])
      expect(refusal(save(revision: 1, product_id: 'gid://shopify/Product/503'))).to eq(['product_unavailable', 422])
    end

    it 'is one without the revision it was made from' do
      [nil, 'one', -1, 1.5, [1]].each { |revision| expect(refusal(save(revision: revision, url: 'https://other.example.com/'))).to eq(['invalid_revision', 422]) }
      expect(refusal(clear(nil))).to eq(['invalid_revision', 422])
    end
  end

  describe 'a store that cannot be asked' do
    it 'is named as in the product search, and a link can still be saved' do
      expect(refusal(save(revision: 0, product_id: boot))).to eq(['not_connected', 404])

      connection = connect_store(status: 'broken')
      expect(refusal(save(revision: 0, product_id: boot))).to eq(['connection_broken', 409])

      connection.update!(status: 'working', scopes: %w[read_orders])
      expect(save(revision: 0, product_id: boot)).to eq('error' => 'missing_scope', 'missing_scopes' => ['read_products'])
      expect(response).to have_http_status(:unprocessable_entity)

      connection.update!(scopes: %w[read_products])
      stub_request(:post, shopify_graphql_url).to_return(status: 503)
      expect(refusal(save(revision: 0, product_id: boot))).to eq(['store_unreachable', 502])

      expect(stored).to eq([])
      save(revision: 0, url: link)
      expect(response).to have_http_status(:ok)
    end
  end

  describe 'access' do
    let(:refused) { [{ 'error' => 'publication_not_found', 'message' => 'This publication is not available to you. Refresh the list.' }, 404] }

    before { save(revision: 0, url: link) }

    it 'is refused in the same words, whatever is bound and whatever is sent' do
      other = create(:account)
      create_page_inbox(other)
      theirs = publication_ref(other, '100000000000001_1001')
      administrator = create(:user, account: account, role: :administrator)
      lost = publication_ref(account, '1_1', source_id: '1')

      answers = [
        -> { read(as: stranger) }, -> { save(as: stranger, revision: 0, url: link) }, -> { save(as: stranger, revision: 9) },
        -> { save(as: stranger, revision: 0, product_id: boot, url: link) }, -> { clear(1, as: stranger) }, -> { read(as: administrator, ref: theirs) },
        -> { read(as: administrator, ref: lost) }, -> { read(ref: '100000000000001_1001') }, -> { read(ref: "#{publication}x") }, -> { read(ref: nil) },
        -> { save(ref: { a: 1 }, revision: 1, url: link) }, -> { save(ref: nil, revision: 1, url: link) }
      ].map { |call| [call.call, response.status] }

      expect(answers.uniq).to eq([refused])
      expect(stored).to eq([['100000000000001_1001', nil, link, 1]])
    end

    it 'ends with the membership of the inbox' do
      InboxMember.find_by!(inbox: inbox, user: agent).destroy!

      expect([read, response.status]).to eq(refused)
      expect([save(revision: 1, url: 'https://other.example.com/'), response.status]).to eq(refused)
    end

    # Past Rails, which would empty the query cache of the request: another process does not.
    { 'the inbox' => 'DELETE FROM inbox_members WHERE user_id = %d', 'the account' => 'DELETE FROM account_users WHERE user_id = %d' }.each do |from, sql|
      it "is looked at again after the store was asked: a member removed from #{from} meanwhile changes nothing" do
        create(:inclamo_shopify_connection, account: account)
        stub_request(:post, shopify_graphql_url).to_return do
          ApplicationRecord.connection.raw_connection.exec(format(sql, agent.id))
          { status: 200, body: { data: shopify_fixture('products_by_ids') }.to_json }
        end

        expect([save(revision: 1, product_id: boot), response.status]).to eq(refused)
        expect(stored).to eq([['100000000000001_1001', nil, link, 1]])
      end
    end

    it 'is closed to the signed out and to a removed member' do
      get "#{base}/binding", params: { publication: publication }
      expect(response).to have_http_status(:unauthorized)

      AccountUser.find_by!(account: account, user: agent).destroy!
      read
      expect(response).to have_http_status(:unauthorized)
    end
  end

  it 'only records: no job, no event, no message, no call to Meta' do
    connect_store
    headers = agent.create_new_auth_token
    allow(Rails.configuration.dispatcher).to receive(:dispatch).and_call_original
    write = -> { put "#{base}/binding", params: { publication: publication, revision: 0, product_id: boot }, headers: headers, as: :json }

    expect { expect { write.call }.not_to(change { [Message, Conversation].map(&:count) }) }.not_to have_enqueued_job

    expect(response).to have_http_status(:ok)
    expect(Rails.configuration.dispatcher).not_to have_received(:dispatch)
    expect(a_request(:any, /facebook\.com|instagram\.com/)).not_to have_been_made
  end

  describe 'what changed' do
    def changes(since, as: agent)
      get "#{base}/bindings", params: { since: since }.compact, headers: as.create_new_auth_token
      response.parsed_body
    end

    it 'names the publications whose choice was written since, cleared ones too' do
      old = bind_publication(account, '100000000000001_1', url: link)
      old.update_columns(updated_at: 1.hour.ago) # rubocop:disable Rails/SkipsModelValidations
      save(revision: 0, url: link)
      save(ref: publication_ref(account, '17900000000000001', source_id: MetaStubs::INSTAGRAM_ID, network: 'instagram'), revision: 0, url: link)
      clear(1)

      given = changes(1.minute.ago.iso8601)

      expect(given['bindings'].map { |one| one.values_at('source', 'publication_id') })
        .to eq([["instagram:#{MetaStubs::INSTAGRAM_ID}", '17900000000000001'], ["facebook:#{MetaStubs::PAGE_ID}", '100000000000001_1001']])
      expect(given['bindings'].last['binding']).to eq(read['binding'])
      expect(given['has_more']).to be(false)
    end

    it 'is asked for from the time of the last answer, and misses nothing written about then' do
      checked_at = changes(1.hour.ago.iso8601)['checked_at']
      expect(Time.iso8601(checked_at)).to be < Time.current

      save(revision: 0, url: link)

      expect(changes(checked_at)['bindings'].pluck('publication_id')).to eq(['100000000000001_1001'])
    end

    it 'comes in parts, each from where the last one ended' do
      stub_const('Api::V1::Accounts::Inclamo::MetaBindingsController::CHANGES', 2)
      (1..5).each { |id| bind_publication(account, "100000000000001_#{id}", url: link).update_columns(updated_at: (60 - id).minutes.ago) } # rubocop:disable Rails/SkipsModelValidations

      since = 2.hours.ago.iso8601
      parts = Array.new(4) { changes(since).tap { |given| since = given['checked_at'] } }

      expect(parts.map { |given| given['bindings'].map { |one| one['publication_id'].last } }).to eq([%w[1 2], %w[2 3], %w[3 4], %w[4 5]])
      expect(parts.pluck('has_more')).to eq([true, true, true, false])
    end

    it "is limited to the member's sources" do
      save(revision: 0, url: link)
      bind_publication(account, '1_1', source_id: '1', url: link)
      other = create(:account)
      bind_publication(other, '100000000000001_9', url: link)

      expect(changes(1.hour.ago.iso8601)['bindings'].pluck('publication_id')).to eq(['100000000000001_1001'])
      expect(changes(1.hour.ago.iso8601, as: stranger)['bindings']).to eq([])
    end

    it 'needs a time, and one that the database can hold' do
      [nil, 'yesterday', '2026-12-20', '999999-01-01T00:00:00Z', '-9999-01-01T00:00:00Z'].each do |since|
        expect(refusal(changes(since))).to eq(['invalid_since', 422]), "took #{since.inspect}"
      end
      %w[0000-01-01T00:00:00Z 1970-01-01T00:00:00Z 9999-12-31T00:00:00Z].each { |since| expect(changes(since)).to include('bindings' => []) }
    end
  end

  it 'answers a Ukrainian account in its language' do
    account.update!(locale: 'uk')

    expect(save(revision: 0)['message']).to eq('Виберіть товар або введіть посилання, щось одне.')
  end
end
