# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/epicentr_shop')

# A reply on its way to an order of Epicentr (capability
# epicentr-order-comments).
RSpec.describe Inclamo::Marketplaces::SendService do
  include_context 'with a shop on Epicentr'

  before do
    comments_on(1, 'Is it ready?')
    poll
  end

  it 'becomes one comment of the order, and comes back as no other message' do
    message = leave(reply("Yes, it is.\nCall us: https://shop.example/call"))
    2.times { poll }

    expect(message.reload).to have_attributes(status: 'sent', external_error: nil, source_id: be_present)
    expect(written_on).to eq(['Is it ready?', "Yes, it is.\nCall us: https://shop.example/call"])
    expect(shown.size).to eq(2)
  end

  it 'arrives twice where it was sent twice, also when nobody answered for the second' do
    first = leave(reply('Yes'))
    travel(10.seconds)
    turns_of_epicentr << :lost
    second = settle(leave(reply('Yes')))
    2.times { poll }

    expect([first.reload, second]).to all(have_attributes(status: 'sent', external_error: nil))
    expect(written_on).to eq(['Is it ready?', 'Yes', 'Yes'])
    expect(shown.last(2)).to eq([%w[outgoing Yes]] * 2)
  end

  # With a page that shows another second for a comment than the answer to it did.
  it 'is known by its words where the order shows it with another time' do
    message = leave(reply('Yes'))
    epicentr_orders.last[:comments].last[:createdAt] = epicentr_time(1.second.from_now)
    2.times { poll }

    expect(message.reload).to be_sent
    expect(shown).to eq([['incoming', 'Is it ready?'], %w[outgoing Yes]])
  end

  {
    'en' => ['Epicentr takes only text here. Nothing was sent. Send the text without a file.',
             'This order is not found on Epicentr, so the reply was not sent.', 'Epicentr refused the reply: Not yet'],
    'uk' => ['Епіцентр приймає тут лише текст. Нічого не надіслано. Надішліть текст без файлу.',
             'Це замовлення не знайдено на Epicentr, тому відповідь не надіслано.', 'Епіцентр не приймає цю відповідь: Not yet']
  }.each do |locale, (file, gone, refused)|
    it "says why it did not leave (#{locale})" do
      account.update!(locale: locale)
      picture = reply('See the picture')
      picture.attachments.create!(account_id: account.id, file_type: :image,
                                  file: { io: Rails.root.join('spec/assets/avatar.png').open, filename: 'a.png', content_type: 'image/png' })

      expect(leave(picture)).to have_attributes(status: 'failed', external_error: file)
      expect(written_on).to eq(['Is it ready?'])

      url = "#{EpicentrOrders::HOST}/v3/orders/#{epicentr_id(1)}/comments"
      refusal = stub_request(:post, url).to_return(status: 400, body: { code: 400, message: 'Not yet' }.to_json)
      expect(leave(reply('Yes'))).to have_attributes(status: 'failed', external_error: refused)
      remove_request_stub(refusal)
      message = reply('Yes')
      epicentr_orders.clear
      expect(leave(message)).to have_attributes(status: 'failed', external_error: gone)
    end
  end

  it 'neither makes nor sends an automatic text' do
    shop.inbox.update!(greeting_enabled: true, greeting_message: 'Good day!')
    comments_on(2, 'And this one?')
    poll

    expect(shown(2)).to eq([['incoming', 'And this one?']])
    place = { account: account, inbox: shop.inbox, conversation: conversation(2) }
    expect(leave(create(:message, **place, message_type: :template, content: 'Hello', sender: nil))).to be_failed
    expect(written_on(2)).to eq(['And this one?'])
  end
end
