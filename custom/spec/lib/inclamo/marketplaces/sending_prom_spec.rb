# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/prom_history')

# A reply in a conversation of Prom or of Bigl goes to the site the buyer wrote
# from, and what went wrong is said with that site's name. Every number, name and
# key is made up.
RSpec.describe Inclamo::Marketplaces::SendService do
  include ActiveJob::TestHelper

  include_context 'with a shop on Prom'

  let(:text_url) { 'https://my.prom.ua/api/v1/chat/send_message' }
  let(:file_url) { 'https://my.prom.ua/api/v1/chat/send_attachments' }
  let(:account) { shop.account }
  let(:person) { create(:user, account: account, role: :administrator) }
  # What Prom answers to the next replies, in turn; then it takes them.
  let(:answers) { [] }
  # [site, dialog, text] of each reply Prom was given; a file has no text.
  let(:given) { [] }
  let(:chat_off) { { status: 'error', message: 'Chat is disabled' } }

  before do
    prom_messages.push(prom_message(1, 9.seconds.ago), prom_message(2, 5.seconds.ago, project: 'biglua'))
    poll
    stub_request(:post, text_url).to_return do |request|
      body = JSON.parse(request.body)
      take(body['project'], body['room_ident'], body['body'])
    end
    stub_request(:post, file_url).to_return do |request|
      take(*%w[project room_ident].map { |name| request.body[/name="#{name}"\r\n(?:[^\r]+\r\n)*\r\n([^\r]+)/, 1] }, nil)
    end
  end

  # What Prom takes is in the dialog from then on.
  def take(project, room, text)
    given << [project, room, text]
    refusal = answers.shift
    return { status: 200, body: refusal.to_json } if refusal

    id = 100 + prom_messages.size
    prom_messages << prom_message(id, Time.current, project: project, room_ident: room, body: text, is_sender: true,
                                                    type: text ? 'message' : 'attachment')
    { status: 200, body: { status: 'ok', data: { message_id: id } }.to_json }
  end

  def reply(text, site: 'bigl', file: false)
    message = Message.create!(account: account, inbox: shop.inbox, conversation: dialog(site: site).conversation, message_type: :outgoing,
                              content: text, sender: person)
    if file
      message.attachments.create!(account: account, file_type: :image,
                                  file: { io: StringIO.new("\x89PNG\r\n\x1A\n".b), filename: 'lamp.png', content_type: 'image/png' })
    end
    message
  end

  def leave(message)
    SendReplyJob.perform_now(message.id)
    message.reload
  end

  def retry!(message)
    Inclamo::ExternalChannels.reply_written!(message)
    message.with_lock { Messages::StatusUpdateService.new(message, 'sent').perform }
    leave(message)
  end

  it 'takes the text and the picture to Bigl alone, where Prom has a dialog of the same name' do
    expect(leave(reply('Here it is', file: true))).to have_attributes(status: 'sent', external_error: nil)

    expect(given).to eq([['biglua', '11_500_buyer', 'Here it is'], ['biglua', '11_500_buyer', nil]])
    poll_again
    expect(texts).to eq(['Text 1'])
    expect(texts(site: 'bigl')).to eq(['Text 2', 'Here it is'])
  end

  it 'looks for one nobody answered for on the site it was sent to' do
    stub_request(:post, text_url).to_timeout
    prom_asked.clear

    message = leave(reply('Yes, it is'))
    travel(1.minute)
    Inclamo::Marketplaces::Settle.call(dialog(site: 'bigl').id)

    expect(message.reload).to have_attributes(source_id: nil)
    expect(prom_asked).to be_present.and(all(include('project' => 'biglua', 'room_ident' => '11_500_buyer')))
  end

  { 'en' => ["Chat is switched off in this shop's settings on Prom, so the reply was not sent. Switch it on there and send again.",
             "Chat is switched off in this shop's settings on Prom. Switch it on there. 1 of 2 parts were sent. Sending again sends the rest."],
    'uk' => ['Чат вимкнено в налаштуваннях магазину на Prom, тому відповідь не надіслано. Увімкніть його там і надішліть ще раз.',
             'Чат вимкнено в налаштуваннях магазину на Prom. Увімкніть його там. Надіслано 1 з 2 частин. Повторне надсилання надішле решту.'] }
    .each do |locale, (whole, rest)|
    it "says that chat is switched off in the shop, and sends the reply once it is on (#{locale})" do
      account.update!(locale: locale)
      answers << chat_off
      message = leave(reply('Yes, it is'))
      expect(message).to have_attributes(status: 'failed', external_error: whole)

      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil)
      expect(prom_messages.pluck(:body)).to eq(['Text 1', 'Text 2', 'Yes, it is'])
    end

    it "says so of the rest where a part has left (#{locale})" do
      account.update!(locale: locale)
      answers.push(nil, chat_off)

      message = leave(reply('Here it is', file: true))

      expect(message).to have_attributes(status: 'failed', external_error: rest)
      expect(retry!(message)).to have_attributes(status: 'sent', external_error: nil)
      expect(given.pluck(2)).to eq(['Here it is', nil, nil])
    end
  end

  it 'names the site of the dialog in any other reason, and the cabinet by its own name' do
    refused = { status: 'error', message: 'The room is banned' }
    answers.push(refused, refused)
    expect(leave(reply('Yes, it is')).external_error).to eq('Bigl refused the reply: The room is banned')
    expect(leave(reply('Yes, it is', site: 'prom')).external_error).to eq('Prom.ua refused the reply: The room is banned')

    stub_request(:post, text_url).to_return(status: 403, body: { error: 'Forbidden' }.to_json)
    expect(leave(reply('Yes, it is')).external_error)
      .to eq('The key may not send messages. Open "Chat: read and write" in the Prom.ua cabinet.')
  end

  # Nobody has written down what Prom says where a shop is not on Bigl.
  describe 'a key that is refused for one reply' do
    before { stub_request(:post, text_url).to_return(status: 401, body: '') }

    it 'does not stop the shop where only Bigl refuses it' do
      check = stub_prom_check

      expect(leave(reply('Yes, it is'))).to have_attributes(status: 'failed', external_error: start_with('Prom.ua does not let this shop'))

      expect(check).to have_been_requested.once
      expect(shop.reload).to have_attributes(status: 'connected', problem: nil)
    end

    it 'does not where the check brings no answer, and the reply is known not to be there' do
      stub_prom_check(answer: { status: 503 })

      expect(leave(reply('Yes, it is'))).to have_attributes(status: 'failed', external_error: start_with('Prom.ua does not let this shop'))
      expect(shop.reload).to be_connected
      expect(dialog(site: 'bigl').message_keys.uncertain).to be_empty
    end

    it 'stops the shop where the check refuses it too' do
      stub_prom_check(answer: { status: 401 })

      expect(leave(reply('Yes, it is'))).to be_failed
      expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
    end

    it 'stops the shop at once where it was for Prom' do
      expect(leave(reply('Yes, it is', site: 'prom'))).to be_failed
      expect(shop.reload).to have_attributes(status: 'refused', problem: 'key_refused')
    end
  end
end
