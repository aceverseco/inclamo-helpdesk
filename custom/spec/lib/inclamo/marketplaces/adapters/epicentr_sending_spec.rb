# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/epicentr_orders')

# How a reply becomes a comment on an order of Epicentr. Every number, name and
# token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Epicentr do
  include_context 'with no marketplace calls counted'
  include EpicentrOrders

  let(:now) { Time.utc(2026, 12, 28, 12, 0, 0) }
  let(:connection) { build(:inclamo_marketplace_connection, platform: 'epicentr', credentials: { 'token' => 'mp_token-for-specs' }) }
  let(:adapter) { Inclamo::Marketplaces.adapter(connection, purpose: :reply) }
  let(:thread) { epicentr_thread }
  let(:url) { "#{EpicentrOrders::HOST}/v3/orders/#{epicentr_id(1)}/comments" }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:text) { "Yes, it is ready.\nCall 0800 to agree: https://example.test/a" }

  before { travel_to(now) }

  def plan(text, files: [])
    adapter.plan(Struct.new(:text, :files).new(text, files))
  end

  def deliver(text = self.text)
    adapter.deliver(thread, plan(text).sole)
  end

  def epicentr_makes(status: 201, body: epicentr_comment(text, now, userId: '7'), **)
    stub_request(:post, url).to_return(status: status, body: body.is_a?(String) ? body : body.to_json, **)
  end

  it_behaves_like 'a marketplace adapter that sends' do
    let(:dialog) { build(:inclamo_marketplace_thread, connection: connection, kind: 'order_comments', external_id: epicentr_id(1)) }
    let(:got) { [] }

    def platform_takes(how)
      refusals = { wrong_key: 401, no_right: 403, throttled: 429, refused: 400, broken: 502 }
      stub = stub_request(:post, url)
      return stub.to_timeout if how == :silent

      stub.to_return do |request|
        got << request
        next { status: 201, body: epicentr_comment(JSON.parse(request.body)['content'], now, userId: '7').to_json } if how == :message

        { status: refusals.fetch(how, 200), body: how == :nonsense ? '<html>Sign in</html>' : '{}' }
      end
    end

    def asked
      got.size
    end

    def shown(unit)
      described_class::Comment.messages([epicentr_comment(unit.text, now, userId: '7').stringify_keys]).sole
    end
  end

  describe '#plan' do
    it 'is one comment with the text as it is' do
      expect(plan(text)).to eq([Inclamo::Marketplaces::Values::Unit.new(kind: :text, text: text, files: [])])
    end

    it 'is two of a text of 2,001 characters, and one of 2,000' do
      expect(plan('а' * 2000).map { |unit| unit.text.size }).to eq([2000])
      expect(plan('а' * 2001).map { |unit| unit.text.size }).to eq([2000, 1])
      sentences = Array.new(60) { |n| "Sentence number #{n} of this long answer." }

      units = plan(sentences.join(' '))

      expect(units.map { |unit| unit.text.size }).to all(be <= 2000)
      expect(units.map(&:text).join(' ')).to eq(sentences.join(' '))
    end

    it 'is nothing of a reply with a file, neither the file nor the text' do
      expect { plan(text, files: ['lamp.png']) }.to raise_error(an_instance_of(errors::Refused)) { |error| expect(error.reason).to eq(:text_only) }
    end

    it 'is nothing of an empty text' do
      expect([plan(nil), plan(" \n")]).to all(eq([]))
    end
  end

  describe '#deliver' do
    it 'writes a comment on the order with the token' do
      call = epicentr_makes

      expect(deliver).to have_attributes(state: :accepted, reason: nil, author_id: '7', author_name: 'Olena Operator')
      headers = { 'Authorization' => 'Bearer mp_token-for-specs', 'Content-Type' => 'application/json' }
      expect(call.with(body: { content: text }.to_json, headers: headers)).to have_been_requested.once
    end

    it 'names the comment as it is named when it is read back' do
      epicentr_makes(body: epicentr_comment(text, now, userId: '7', createdAt: '2026-12-28T12:00:00.000Z'))
      sent = deliver.external_id
      epicentr_orders << epicentr_order(1, now - 1.day, comments: [epicentr_comment(text, now - 60), epicentr_comment(text, now, userId: '7')])
      stub_epicentr

      expect(adapter.read(thread, since: now - 1.day).messages.map(&:external_id)).to match([be_present, sent])
    end

    it 'is known by its text where Epicentr shows it with another second' do
      expect(adapter.fingerprint(plan(text).sole))
        .to eq(adapter.fingerprint(described_class::Comment.messages([epicentr_comment(" #{text} ", now + 1).stringify_keys]).sole))
    end

    it 'has no name for a comment that Epicentr says it made and does not show' do
      epicentr_makes(body: '')
      expect(deliver).to have_attributes(external_id: nil, state: :accepted, author_id: nil, author_name: nil)

      [{}, [], epicentr_comment(text, now, userId: nil), epicentr_comment(text, now, createdAt: 'now')].each do |body|
        epicentr_makes(body: body)
        expect(deliver).to have_attributes(external_id: nil, state: :accepted), "for #{body.inspect}"
      end
      epicentr_makes(status: 204, body: '')
      expect(deliver).to have_attributes(external_id: nil, state: :accepted)
    end

    it 'leaves open whether there is one when the answer says nothing of it' do
      [{ status: 200, body: '<html>Sign in</html>' }, { status: 200, body: { code: 0 } }, { status: 200, body: '' }].each do |answer|
        epicentr_makes(**answer)
        expect { deliver }.to raise_error(errors::InvalidResponse) { |error| expect(error).to be_outcome_unknown }, "for #{answer.inspect}"
      end
    end

    it "gives Epicentr's words for a refusal, by the fields it names, and keeps them out of the error's message" do
      general = 'Sorry, something went wrong. Code: Invalid request parameters.'
      { { code: 400, message: general, errors: { content: ['The order is not confirmed.', 'Try later.'], id: ['Wrong.'] } } =>
          'The order is not confirmed. Try later. Wrong.',
        { code: 400, message: general } => general, { code: 400, message: general, errors: {} } => general,
        { code: 422, message: ['One.', 'Two.'] } => 'One. Two.',
        { message: "Long #{'a' * 300}" } => "Long #{'a' * 195}", [] => nil, {} => nil, '' => nil }.each do |body, words|
        epicentr_makes(status: 400, body: body)

        expect { deliver }.to raise_error(an_instance_of(errors::Refused)) { |error|
          expect(error).to have_attributes(reason: words, http_status: 400, outcome_unknown?: false, message: 'epicentr answered 400')
        }, "for #{body.inspect}"
      end
    end

    { 401 => 'Unauthorized', 403 => 'Forbidden', 429 => 'Throttled' }.each do |status, error|
      it "raises #{error} for #{status}: nothing was written" do
        epicentr_makes(status: status, body: { code: status, message: 'entity.not_found' })

        expect { deliver }.to raise_error(an_instance_of(errors.const_get(error))) { |raised| expect(raised).not_to be_outcome_unknown }
      end
    end

    it 'says that the order is not found: nothing was written' do
      epicentr_makes(status: 404, body: { code: 404, message: 'entity.not_found' })

      expect { deliver }.to raise_error(an_instance_of(errors::Refused)) { |error|
        expect(error).to have_attributes(reason: :order_not_found, http_status: 404, outcome_unknown?: false)
      }
    end

    it 'does not know what became of it when the connection breaks, no answer comes, or Epicentr fails' do
      { to_timeout: [], to_raise: [Errno::ECONNRESET], to_return: [{ status: 502, body: '<html>' }] }.each do |fate, details|
        stub_request(:post, url).public_send(fate, *details)

        expect { deliver }.to raise_error(errors) { |error|
          expect(error).to be_outcome_unknown
          expect("#{error.message} #{error.inspect} #{error.cause.inspect}").not_to match(/mp_token|ready/)
        }
      end
      expect(a_request(:post, url)).to have_been_made.times(3)
    end
  end
end
