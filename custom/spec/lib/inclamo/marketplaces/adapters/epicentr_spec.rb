# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/epicentr_orders')

# What Epicentr is and how its token is checked, with answers in the form of its
# specification. Every number, name and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Epicentr do
  include_context 'with no marketplace calls counted'
  include EpicentrOrders

  let(:connection) { build(:inclamo_marketplace_connection, platform: 'epicentr', credentials: { 'token' => 'mp_token-for-specs' }) }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:orders_url) { EpicentrOrders::ORDERS_URL }

  def platform_answers(how)
    return epicentr_refuses(how) unless how == :dialogs

    epicentr_orders.replace([epicentr_order(1, 2.days.ago)])
    stub_epicentr
  end

  def check
    Inclamo::Marketplaces.adapter(connection, purpose: :check).check
  end

  it_behaves_like 'a marketplace adapter'

  it "is Epicentr's call centre and not the buyer, who may open a conversation and whose side is not told" do
    expect(described_class).to have_attributes(key: 'epicentr', title: 'Epicentr', counterpart: :platform_operator, author_roles?: false)
    expect(described_class.channel('')).to eq('epicentr')
  end

  it 'asks for a token alone: tokens do not end by themselves' do
    expect(described_class.credential_fields.sole).to have_attributes(name: 'token', secret: true, required: true, kind: :text)
  end

  it 'reads the orders every five minutes' do
    expect(described_class.feeds(connection).map { |feed| [feed.key, feed.seconds] }).to eq([['orders', 300]])
  end

  it 'takes text of 2,000 characters with links and contacts, no file, and no text that is written for buyers' do
    expect(described_class.rules).to have_attributes(text_limit: 2000, split: true, links: true, contacts: true, forbidden: [], file_types: [],
                                                     automatic_texts: [])
  end

  describe 'its address' do
    def base_url(address, tests: nil)
      with_modified_env(INCLAMO_MARKETPLACE_EPICENTR_URL: address, INCLAMO_E2E: tests) { described_class.base_url }
    end

    it "is the one of the documents' example, or another the operator names" do
      expect([base_url(nil), base_url(' ')]).to all(eq('https://mp-api.epicentrm.com.ua'))
      expect(base_url(' https://merchant-api.epicentrm.com.ua/ ')).to eq('https://merchant-api.epicentrm.com.ua')
    end

    it 'may be without https for a stand-in, in the end-to-end environment only' do
      expect(base_url('http://stand-in.test/epicentr', tests: '1')).to eq('http://stand-in.test/epicentr')
      expect { base_url('http://stand-in.test/epicentr') }.to raise_error(errors::Unreachable)
    end

    ['http://mp-api.epicentrm.com.ua', 'mp-api.epicentrm.com.ua', 'https://', 'https://a b', 'ftp://example.test', 'https://user:word@example.test',
     'https://example.test?token=1'].each do |address|
      it "is not #{address}: nothing is asked, and the error names the setting alone" do
        with_modified_env(INCLAMO_MARKETPLACE_EPICENTR_URL: address, INCLAMO_E2E: nil) do
          expect { check }.to raise_error(an_instance_of(errors::Unreachable)) { |error|
            expect(error.message).to eq('INCLAMO_MARKETPLACE_EPICENTR_URL is not an https address')
            expect(error.cause).to be_nil
            expect(error).not_to be_outcome_unknown
          }
        end
        expect(a_request(:any, /./)).not_to have_been_made
      end
    end

    it 'is where the token goes' do
      call = stub_request(:get, 'https://merchant-api.epicentrm.com.ua/v4/oms/orders?limit=1').to_return(status: 200, body: { items: [] }.to_json)

      with_modified_env(INCLAMO_MARKETPLACE_EPICENTR_URL: 'https://merchant-api.epicentrm.com.ua') { check }

      expect(call).to have_been_requested.once
    end
  end

  describe '#check' do
    it 'asks for one order with the token' do
      platform_answers(:dialogs)

      check

      expect(a_request(:get, orders_url).with(query: { limit: '1' }, headers: { 'Authorization' => 'Bearer mp_token-for-specs' }))
        .to have_been_made.once
    end

    it "takes the company's number from the order, and nothing of the buyer" do
      platform_answers(:dialogs)

      identity = check

      expect(identity).to have_attributes(external_account_id: EpicentrOrders::COMPANY, name: nil, expires_at: nil)
      EpicentrOrders::BUYERS.each { |word| expect(identity.inspect).not_to include(word) }
    end

    it 'takes the token of a shop without orders, without a number' do
      stub_epicentr

      expect(check.external_account_id).to be_nil
    end

    it 'does not take JSON of another form for an answer' do
      [{}, { items: nil }, { items: {} }, [], '"ok"', 'null', ''].each do |answer|
        stub_request(:get, orders_url).with(query: { limit: '1' }).to_return(status: 200, body: answer.is_a?(String) ? answer : answer.to_json)

        expect { check }.to raise_error(errors::InvalidResponse), "for #{answer.inspect}"
      end
    end

    # A page is of what stands before Epicentr: no shop is stopped for it, and
    # nobody is told that his token is wrong.
    it 'takes a page in place of an answer for no answer, whatever its status' do
      [200, 302, 401, 403, 404].each do |status|
        stub_request(:get, orders_url).with(query: { limit: '1' })
                                      .to_return(status: status, body: "\n<!DOCTYPE html><p>Checking</p>", headers: { 'Content-Type' => 'text/html' })

        expect { check }.to raise_error(an_instance_of(errors::InvalidResponse)), "for #{status}"
      end
    end

    it 'takes a refusal without a word for what its status says' do
      { 401 => errors::Unauthorized, 403 => errors::Forbidden }.each do |status, error|
        stub_request(:get, orders_url).with(query: { limit: '1' }).to_return(status: status, body: '')

        expect { check }.to raise_error(an_instance_of(error))
      end
    end

    it 'refuses a token no header can carry without asking Epicentr' do
      calls = stub_epicentr
      ["mp_token\nX-Other: 1", 'ключ', 'mp token', ''].each do |token|
        connection.credentials = { 'token' => token }

        expect { check }.to raise_error(errors::Unauthorized), "for #{token.inspect}"
      end
      expect(calls).not_to have_been_requested
    end
  end

  describe 'connecting' do
    around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'epicentr') { example.run } }

    def connect(token, name: 'Example Lamps')
      Inclamo::Marketplaces::Connect.call(account: create(:account), platform: 'epicentr', name: name, credentials: { 'token' => token })
    end

    it 'makes an inbox named after Epicentr and the shop' do
      platform_answers(:dialogs)

      connection = connect('mp_first')

      expect(connection).to have_attributes(status: 'connected', external_account_id: EpicentrOrders::COMPANY, credential_expires_at: nil)
      expect(connection.inbox.name).to eq('Epicentr · Example Lamps')
      expect(connection.feeds.map(&:key)).to eq(['orders'])
    end

    it 'refuses a second token of a company that is connected already, and takes one of another company' do
      platform_answers(:dialogs)
      connect('mp_first')

      expect { connect('mp_second') }.to raise_error(Inclamo::Marketplaces::Refusal) { |refusal| expect(refusal.code).to eq(:connected_elsewhere) }
      expect(Inclamo::MarketplaceConnection.count).to eq(1)

      epicentr_orders.replace([epicentr_order(2, 1.day.ago, companyId: 'a35dc1a3-dc5e-4e9a-9f32-7a81fcb5e9b2')])
      expect(connect('mp_third')).to be_connected
    end
  end
end
