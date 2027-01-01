# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/olx_chats')

# The address OLX is given to fetch a file of a reply from (capability
# olx-chat), with the files on a local disk.
RSpec.describe Inclamo::Marketplaces::FileAddress, type: :request do
  let(:blob) { stored('lamp.png', 'the lamp') }
  let(:address) { described_class.of(blob) }

  around do |example|
    with_modified_env(OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs', INCLAMO_E2E: nil) { example.run }
  end

  def stored(name, content)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: name, content_type: 'image/png')
  end

  # What is logged meanwhile, SQL included, at the most talkative level.
  def logged
    lines = StringIO.new
    logger = ActiveSupport::Logger.new(lines, level: :debug)
    [Rails, ActionController::Base, ActiveRecord::Base].each { |one| allow(one).to receive(:logger).and_return(logger) }
    yield
    lines.string
  end

  it 'is a whole address of this helpdesk that gives the file itself, to anybody who has it' do
    expect(blob.service).to be_an_instance_of(ActiveStorage::Service::DiskService)
    expect(address).to match(%r{\Ahttps?://[^/]+/rails/active_storage/blobs/proxy/\S+/lamp\.png\z})

    get address

    expect(response).to have_http_status(:ok)
    expect(response.body).to eq('the lamp')
    expect(response.media_type).to eq('image/png')
  end

  it 'is made of an attached file too, and leads to that file only' do
    message = create(:message)
    attachment = message.attachments.new(account_id: message.account_id, file_type: :image)
    attachment.file.attach(stored('desk.png', 'the desk'))
    attachment.save!

    get described_class.of(attachment.file)
    expect(response.body).to eq('the desk')

    # The name at the end is for show: the signature says which file it is.
    get address.sub('lamp.png', 'desk.png')
    expect(response.body).to eq('the lamp')
  end

  it 'is not found with a changed signature' do
    signed = address[%r{proxy/([^/]+)/}, 1]
    changed = signed.dup.tap { |one| one[-1] = one[-1] == '0' ? '1' : '0' }

    get address.sub(signed, changed)

    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include('the lamp')
  end

  it 'ends after a day' do
    address

    travel(23.hours + 59.minutes)
    get address
    expect(response).to have_http_status(:ok)

    travel(1.hour)
    get address
    expect(response).to have_http_status(:not_found)
  end

  # Whoever has the address has the file.
  it 'is in no line about sending, whatever OLX answers' do
    connection = create(:inclamo_marketplace_connection, :signed_in)
    call = "#{OlxChats::PARTNER}/threads/chat-a/messages"
    thread = Struct.new(:external_id).new('chat-a')
    blob
    said = []

    lines = logged do
      file = Struct.new(:name, :size, :url).new('lamp.png', 8, address)
      unit = Inclamo::Marketplaces::Values::Unit.new(kind: :text_with_files, text: 'A picture', files: [file])
      answers = [{ status: 200, body: '{}' }, { status: 502 }, { status: 403, body: OlxChats::BLOCK_PAGE }, { status: 404, body: '{}' },
                 { status: 400, body: { error: { detail: "#{address} does not open" } }.to_json }]
      answers.each do |answer|
        OlxChats.forget_calls
        sent = stub_request(:post, call).to_return(**answer)
        Inclamo::Marketplaces.with_fresh_token(connection, purpose: :reply) { |adapter| adapter.deliver(thread, unit) }
        expect(sent).to have_been_requested
      rescue Inclamo::Marketplaces::Error => e
        said << e.message << e.inspect << e.try(:reason).to_s
        Rails.logger.warn("#{e.class.name}: #{e.message}")
      end
    end

    expect(said.size).to eq(12)
    expect(lines).to include('olx answered 400')
    signed = address[%r{proxy/([^/]+)/}, 1]
    expect("#{lines} #{said.join(' ')}").not_to match(/#{Regexp.escape(signed)}|active_storage|does not open.*http/)
  end
end
