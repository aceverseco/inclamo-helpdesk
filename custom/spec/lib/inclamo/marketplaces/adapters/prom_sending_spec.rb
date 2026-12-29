# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/prom_history')

# How a reply leaves for a dialog on Prom. Every number, name and key is made
# up.
RSpec.describe Inclamo::Marketplaces::Adapters::Prom do
  include_context 'with no marketplace calls counted'
  include PromHistory

  let(:text_url) { 'https://my.prom.ua/api/v1/chat/send_message' }
  let(:file_url) { 'https://my.prom.ua/api/v1/chat/send_attachments' }
  let(:values) { Inclamo::Marketplaces::Values }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:connection) do
    build(:inclamo_marketplace_connection, platform: 'prom', credentials: { 'token' => 'prom-key-for-specs' }, started_at: 1.hour.ago)
  end
  let(:dialog) { build(:inclamo_marketplace_thread, connection: connection, site: 'prom', external_id: '11_500_buyer') }
  let(:sender) { Inclamo::Marketplaces.adapter(connection, purpose: :reply) }
  # The requests Prom got, in their order.
  let(:got) { [] }

  def prom_answers(status: 200, body: { status: 'ok', data: { message_id: 4001 } }, headers: {})
    [text_url, file_url].each do |url|
      stub_request(:post, url).to_return do |request|
        got << request
        { status: status, body: body.is_a?(String) ? body : body.to_json, headers: headers }
      end
    end
  end

  def text_unit(text = 'Good day')
    values::Unit.new(kind: :text, text: text, files: [])
  end

  def file_unit(name: 'photo.png', type: 'image/png', content: "\x89PNG".b, opener: nil)
    opener ||= ->(&block) { block.call(StringIO.new(content)) }
    values::Unit.new(kind: :files, text: nil, files: [values::ReplyFile.new(name: name, content_type: type, size: content.bytesize, url: nil,
                                                                            opener: opener)])
  end

  # The parts of a request with a file, by name.
  def form(request)
    Rack::Multipart.parse_multipart({ 'rack.input' => StringIO.new(request.body), 'CONTENT_TYPE' => request.headers['Content-Type'],
                                      'CONTENT_LENGTH' => request.body.bytesize.to_s })
  end

  it_behaves_like 'a marketplace adapter that sends' do
    def platform_takes(how)
      case how
      when :message then prom_answers
      when :wrong_key then prom_answers(status: 401, body: { error: 'Not Authenticated' })
      when :no_right then prom_answers(status: 403, body: { error: 'Forbidden' })
      when :throttled then prom_answers(status: 429)
      when :refused then prom_answers(status: 400, body: { status: 'error', message: 'Bad request' })
      when :broken then prom_answers(status: 502, body: '<html>Bad gateway</html>')
      when :nonsense then prom_answers(body: '<html>Sign in</html>')
      when :silent then [text_url, file_url].each { |url| stub_request(:post, url).to_timeout }
      end
    end

    def asked
      got.size
    end

    # As Prom's history has it: the text with its line breaks, a file under a
    # name of Prom's own.
    def shown(unit)
      files = unit.files.map do |file|
        { attachment_uid: 'a1b2', attachment_name: "chat_#{file.size}.png", attachment_size: file.size, attachment_mime_type: file.content_type,
          attachment_url: 'https://files.example/a1b2' }
      end
      row = prom_message(4001, Time.current, is_sender: true, body: unit.text, type: files.any? ? 'attachment' : 'message', attachments: files)
      described_class::Entry.new(row.deep_stringify_keys, Time.current).message
    end
  end

  it 'sends a text to the dialog with the key, as JSON in UTF-8' do
    prom_answers

    delivery = sender.deliver(dialog, text_unit("Доброго дня!\nЄ в наявності 👍"))

    expect(delivery).to eq(values::Delivery.new(external_id: '4001', state: :accepted, reason: nil))
    expect(got.size).to eq(1)
    expect(got.first.headers).to include('Authorization' => 'Bearer prom-key-for-specs', 'Content-Type' => 'application/json; charset=utf-8')
    expect(JSON.parse(got.first.body)).to eq('room_ident' => '11_500_buyer', 'project' => 'promua', 'body' => "Доброго дня!\nЄ в наявності 👍")
  end

  it 'sends a file with its own type, a picture as a picture and a document as a file' do
    prom_answers

    sender.deliver(dialog, file_unit(name: 'фото "42".png'))
    sender.deliver(dialog, file_unit(name: 'act.pdf', type: 'application/pdf', content: "%PDF\r\n\x00".b))

    picture, document = got.map { |request| form(request) }
    expect(picture.slice('room_ident', 'project', 'attachments_type'))
      .to eq('room_ident' => '11_500_buyer', 'project' => 'promua', 'attachments_type' => 'IMAGE')
    expect(picture['attachments']).to include(type: 'image/png')
    expect(picture['attachments'][:filename].dup.force_encoding('UTF-8')).to eq('фото _42_.png')
    expect(document['attachments_type']).to eq('FILE')
    expect([document['attachments'][:type], document['attachments'][:tempfile].read.b]).to eq(['application/pdf', "%PDF\r\n\x00".b])
  end

  it 'names the site of the dialog with a text and with a file: the same name may stand on both' do
    prom_answers
    dialog.site = 'bigl'

    sender.deliver(dialog, text_unit)
    sender.deliver(dialog, file_unit)

    text, file = got
    expect(JSON.parse(text.body)).to include('room_ident' => '11_500_buyer', 'project' => 'biglua')
    expect(form(file)).to include('room_ident' => '11_500_buyer', 'project' => 'biglua')
  end

  it 'takes the number of the message from either place, and lives without one' do
    answers = { { status: 'ok', data: { message_id: 4001 } } => '4001', { status: 'ok', message_id: 4002 } => '4002',
                { status: 'ok', data: { message_id: '4003' } } => '4003', { status: 'ok' } => nil, { status: 'ok', data: nil } => nil }
    answers.each do |body, number|
      prom_answers(body: body)
      expect(sender.deliver(dialog, text_unit).external_id).to eq(number)
    end
  end

  it 'takes an answer that is neither a yes nor a no for an open question' do
    [{}, { data: {} }, []].each do |body|
      prom_answers(body: body)
      expect { sender.deliver(dialog, text_unit) }.to raise_error(errors::InvalidResponse) { |raised| expect(raised).to be_outcome_unknown }
    end
  end

  it 'heeds an error that comes with the status 200, in the words of Prom' do
    prom_answers(body: { status: 'error', message: "  Room is\n closed " })

    expect { sender.deliver(dialog, text_unit) }.to raise_error(errors::Refused) { |raised|
      expect(raised).to have_attributes(reason: 'Room is closed', outcome_unknown?: false)
      expect(raised.message).not_to include('closed')
    }
  end

  it 'has a word of ours for a shop whose chat is switched off, for a text and for a file' do
    ['Chat is disabled', ' chat is  disabled. '].each do |message|
      prom_answers(body: { status: 'error', message: message })

      [text_unit, file_unit].each do |unit|
        expect { sender.deliver(dialog, unit) }.to raise_error(errors::Refused) { |raised|
          expect(raised).to have_attributes(reason: :chat_off, outcome_unknown?: false, cause: nil)
        }
      end
    end
  end

  it 'leaves any other refusal as Prom wrote it, also one that speaks of the chat' do
    ['The chat is disabled for this buyer', 'Chat is disabledish', 'No such room'].each do |message|
      prom_answers(body: { status: 'error', message: message })
      expect { sender.deliver(dialog, text_unit) }.to raise_error(errors::Refused) { |raised| expect(raised.reason).to eq(message) }
    end
  end

  it 'names the right that is missing' do
    prom_answers(status: 403)

    expect { sender.deliver(dialog, text_unit) }.to raise_error(errors::Forbidden) { |raised| expect(raised.right).to eq(:chat) }
  end

  it 'asks Prom nothing when the file cannot be read, whatever our storage says' do
    prom_answers
    [ActiveStorage::FileNotFoundError, Errno::ENOENT, Net::ReadTimeout].each do |error|
      broken = file_unit(opener: ->(&_block) { raise error })

      expect { sender.deliver(dialog, broken) }.to raise_error(errors::Refused) { |raised|
        expect(raised).to have_attributes(reason: :file_missing, outcome_unknown?: false, cause: nil)
      }
    end
    expect(got).to be_empty
  end

  it 'gives a file a longer time than a text' do
    prom_answers
    limits = []
    allow(Inclamo::Marketplaces::Http).to receive(:request).and_wrap_original do |original, *args, **named|
      limits << named[:time_limit]
      original.call(*args, **named)
    end

    sender.deliver(dialog, text_unit)
    sender.deliver(dialog, file_unit)

    expect(limits).to eq([10, 60])
  end

  it 'refuses a dialog of no site, or of one it does not know, before it asks' do
    ['', nil, 'another'].each do |site|
      dialog.site = site

      [text_unit, file_unit].each { |unit| expect { sender.deliver(dialog, unit) }.to raise_error(errors::NotFound) }
      expect { sender.read(dialog, since: 1.hour.ago) }.to raise_error(errors::NotFound)
    end
    expect(got).to be_empty
    expect(a_request(:any, /my\.prom\.ua/)).not_to have_been_made
  end
end
