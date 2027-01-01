# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_chats')

# How a reply leaves for OLX, and what OLX's refusals say to whoever wrote it
# (capability olx-chat). Every number, name, text and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Olx do
  let(:connection) do
    build(:inclamo_marketplace_connection, :signed_in, credentials: { 'access_token' => 'olx-access-for-specs', 'refresh_token' => 'r' })
  end
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:thread) { Struct.new(:external_id).new('00000000-0000-4000-8000-000000000001') }
  let(:call) { "#{OlxChats::PARTNER}/threads/#{thread.external_id}/messages" }
  let(:adapter) { Inclamo::Marketplaces.adapter(connection, purpose: :reply) }
  # A file of a reply, and the reply, as the engine hands them over.
  let(:file) { Struct.new(:name, :size, :url) }
  let(:reply) { Struct.new(:text, :files) }

  around { |example| with_modified_env(INCLAMO_E2E: nil, OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { example.run } }

  def files(count)
    Array.new(count) { |n| file.new("lamp-#{n}.png", 100, "https://helpdesk.example.com/files/signed-#{n}/lamp.png") }
  end

  def plan(text, count = 0)
    adapter.plan(reply.new(text, files(count))).map { |unit| [unit.kind, unit.text, unit.files.map(&:name)] }
  end

  def deliver(text = 'It is still for sale', count = 0)
    unit = Inclamo::Marketplaces::Values::Unit.new(kind: count.zero? ? :text : :text_with_files, text: text, files: files(count))
    adapter.deliver(thread, unit)
  end

  def olx_answers(body, status: 200, headers: {})
    OlxChats.forget_calls
    stub_request(:post, call).to_return(status: status, body: body.is_a?(String) ? body : body.to_json, headers: headers)
  end

  def failure
    yield
    nil
  rescue errors => e
    e
  end

  describe 'the rules' do
    it 'are 4000 characters, split, and nine pictures of 10 MB' do
      expect(described_class.rules).to have_attributes(text_limit: 4000, split: true, links: true, contacts: true, forbidden: [],
                                                       file_types: %w[image/jpeg image/png], file_size: 10.megabytes, files_per_reply: 9,
                                                       files_need_text: true, automatic_texts: Inclamo::Marketplaces::Rules::AUTOMATIC_TEXTS)
    end
  end

  describe '#plan' do
    it 'is one message for a text, with its files or without them' do
      expect(plan('Good day')).to eq([[:text, 'Good day', []]])
      expect(plan('Good day', 2)).to eq([[:text_with_files, 'Good day', %w[lamp-0.png lamp-1.png]]])
      expect(plan("Good day\n\nIt is 5 < 6 & \"new\"")).to eq([[:text, "Good day\n\nIt is 5 < 6 & \"new\"", []]])
    end

    it 'puts the files into the last part of a long text' do
      words = Array.new(1200) { |n| "word#{n}" }

      parts = plan(words.join(' '), 9)

      expect(parts.map(&:first)).to eq([*[:text] * (parts.size - 1), :text_with_files])
      expect(parts.size).to eq(3)
      expect(parts.map { |part| part.second.length }).to all(be_between(1, 4000))
      expect(parts.flat_map { |part| part.second.split }).to eq(words)
      expect(parts.map { |part| part.third.size }).to eq([0, 0, 9])
    end

    it 'prints neither the text nor the address of a file' do
      unit = adapter.plan(reply.new('My address is a secret', files(1))).sole

      expect(unit.files.sole.url).to include('signed-0')
      expect("#{unit} #{unit.inspect}").not_to match(/secret|signed|lamp/)
    end

    it 'takes no file without a text, and asks OLX nothing' do
      [nil, '', "  \n "].each do |text|
        raised = failure { plan(text, 1) }

        expect(raised).to be_an_instance_of(errors::Refused).and(have_attributes(reason: :text_required, outcome_unknown?: false)), text.inspect
        expect(raised.message).not_to match(/lamp|signed/)
      end
      expect(WebMock).not_to have_requested(:any, /olx/)
    end
  end

  describe '#deliver' do
    it 'posts the text with the addresses of its files, for the access of the account' do
      sent = olx_answers({ data: { uuid: 'message-1' } })

      expect(deliver('Two pictures', 2)).to have_attributes(external_id: 'message-1', state: :accepted, reason: nil)

      addresses = files(2).map { |one| { url: one.url } }
      headers = { 'Authorization' => 'Bearer olx-access-for-specs', 'Version' => '2.0', 'Content-Type' => 'application/json' }
      body = { text: 'Two pictures', attachments: addresses }.to_json
      expect(sent.with(headers: headers) { |asked| asked.body == body }).to have_been_requested.once
    end

    it 'names no attachments where there are none' do
      sent = olx_answers({ data: { uuid: 'message-1' } })

      deliver("Good day,\n\"new\"")

      expect(sent.with { |asked| asked.body == { text: "Good day,\n\"new\"" }.to_json }).to have_been_requested.once
    end

    it "takes the message's name where OLX tells it, in either form, and no other" do
      { { data: { id: 5, uuid: 'message-1' } } => 'message-1', { uuid: 'message-1' } => 'message-1', '' => nil, {} => nil, [] => nil, 'OK' => nil,
        { data: nil } => nil, { data: { id: 5 } } => nil, { data: { uuid: 'not a name' } } => nil, { data: [{ uuid: 'message-1' }] } => nil,
        { data: { uuid: '00000000-0000-4000-8000-000000000001' } } => nil }.each do |body, name|
        olx_answers(body)

        expect(deliver).to have_attributes(external_id: name, state: :accepted), body.inspect
      end
    end

    it 'does not take a 200 with an error for a message that was sent, nor for one that was not' do
      [{ error: { status: 400, title: 'Bad Request' } }, { data: { error: { status: 400, detail: 'Bad' } } }].each do |body|
        olx_answers(body)

        expect(failure { deliver }).to be_an_instance_of(errors::InvalidResponse).and(have_attributes(outcome_unknown?: true)), body.inspect
      end
    end

    it 'knows a chat that is gone' do
      olx_answers({ error: { status: 404, title: 'Not Found' } }, status: 404)

      expect(failure { deliver }).to be_an_instance_of(errors::ThreadClosed).and(have_attributes(http_status: 404, outcome_unknown?: false))
    end

    it 'leaves open what became of a message without an answer' do
      stub_request(:post, call).to_timeout
      expect(failure { deliver }).to have_attributes(outcome_unknown?: true)

      olx_answers('', status: 502)
      expect(failure { deliver }).to be_an_instance_of(errors::Unavailable).and(have_attributes(outcome_unknown?: true))
    end

    it 'sends nothing a second time by itself' do
      calls = olx_answers('', status: 502)

      failure { deliver }

      expect(calls).to have_been_requested.once
    end
  end

  describe "OLX's own words about a refusal" do
    def reason(body, status: 400)
      olx_answers(body, status: status)
      failure { deliver('My address is a secret', 1) }.tap { |raised| expect(raised).to be_an_instance_of(errors::Refused) }.reason
    end

    it 'are its details about the fields, in both forms' do
      fault = { status: 400, title: 'Invalid request', detail: 'Data validation error occurred',
                validation: [{ field: 'text', title: 'Too long', detail: 'This value is too long.' },
                             { field: 'attachments', title: 'Not a picture' }] }

      expect(reason({ error: fault })).to eq('This value is too long. Not a picture')
      expect(reason({ data: { error: fault } })).to eq('This value is too long. Not a picture')
    end

    it 'are the detail or the title where no field is named' do
      expect(reason({ data: { error: { status: 400, title: 'Bad Request', detail: 'Missing required header' } } })).to eq('Missing required header')
      expect(reason({ error: { status: 400, title: 'Bad Request', validation: nil } })).to eq('Bad Request')
    end

    it 'are nothing where OLX says nothing we know the form of' do
      ['', '<html></html>', '[]', { error: 'bad_request' }, { error: {} }, { data: [] }, { error: { validation: 'text', title: 5 } }].each do |body|
        expect(reason(body)).to be_nil.or(eq('5')), body.inspect
      end
    end

    # Whoever has the address of a file has the file.
    it 'never repeat an address, and are short' do
      olx = reason({ error: { validation: [{ detail: "#{files(1).first.url} could not be used." }, { detail: 'x' * 500 }] } })

      expect(olx).to start_with('could not be used. x').and(have_attributes(length: 200))
    end

    it 'stay out of the message of the error, which goes to the log' do
      olx_answers({ error: { validation: [{ detail: 'My address is not allowed' }] } }, status: 400)

      raised = failure { deliver('My address is a secret', 1) }

      expect("#{raised.message} #{raised.inspect} #{raised.cause.inspect}").not_to match(/address|signed|secret|olx-access/)
    end
  end

  describe 'the block of our address' do
    def blocked(body: OlxChats::BLOCK_PAGE, headers: {}, status: 403)
      olx_answers(body, status: status, headers: headers)
      failure { deliver }
    end

    it "is told by OLX's page, with the number OLX asks for" do
      expect(blocked).to be_an_instance_of(errors::EgressBlocked).and(have_attributes(retry_after: 1800, outcome_unknown?: false))
      expect(blocked.message).to eq('olx shut this address out, Request ID sY4_bCTYW2pwfH5dGXYjdY1843RY6uKYMLSsxy2dDJS9_JbTqrITGw==')
      expect(blocked(body: '<html></html>').message).to eq('olx shut this address out')
      expect(blocked(body: "Request ID: \xFF\xFE".b).message).to eq('olx shut this address out')
    end

    it 'is no 403 in JSON: that is about this call' do
      expect(blocked(body: { error: { status: 403, title: 'Forbidden' } })).to be_an_instance_of(errors::Forbidden)
    end

    it 'can be made short in the end-to-end environment only, and never shorter than OLX says' do
      { %w[1 5] => 5, [nil, '5'] => 1800, %w[0 5] => 1800, ['1', ''] => 1800, %w[1 0] => 1800, %w[1 -5] => 1800,
        %w[1 soon] => 1800 }.each do |(environment, seconds), wait|
        with_modified_env(INCLAMO_E2E: environment, INCLAMO_MARKETPLACE_OLX_PAUSE_SECONDS: seconds) do
          expect(blocked.retry_after).to eq(wait), [environment, seconds].inspect
          expect(blocked(headers: { 'Retry-After' => '60' }).retry_after).to eq(60)
        end
      end
    end
  end
end
