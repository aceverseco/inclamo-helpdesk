# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

# What Rozetka forbids in a chat, on the way from a reply here to the text that
# leaves. Every number is made up, also the one written as a Ukrainian one.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  let(:account) { create(:account) }
  let(:shop) { create(:inclamo_marketplace_connection, :with_inbox, account: account, platform: 'rozetka') }
  let(:conversation) { create(:conversation, account: account, inbox: shop.inbox) }
  let(:person) { create(:user, account: account) }
  let(:bot) { create(:agent_bot, account: account) }

  def reply(content, sender: person, **)
    create(:message, account: account, inbox: shop.inbox, conversation: conversation, message_type: :outgoing, content: content, sender: sender, **)
  end

  # The text as it leaves.
  def left(message)
    Inclamo::Marketplaces::Outgoing.prepare(Message.find(message.id), described_class).text
  end

  # What the message says when it does not.
  def refused(message, locale = 'en')
    left(message)
    'it left'
  rescue Inclamo::Marketplaces::NotSent => e
    e.sentence(locale)
  end

  describe "a person's reply" do
    {
      'Ціна = 100 грн' => '=', 'Лампа + абажур' => '+', 'Вага < 5 кг' => '<', 'Вага > 5 кг' => '>', 'Кошик -> Оплата' => '->',
      'Кошик => Оплата' => '=>', 'Від >= 5 кг' => '>=', 'Можна <b>забрати</b>' => '<', 'Телефонуйте 067 123 45 67' => '067 123 45 67',
      'Дивіться https://example.com/lamp' => 'https://example.com/lamp', 'Пишіть на shop@example.com' => 'shop@example.com'
    }.each do |text, fragment|
      it "does not leave with #{fragment}, and names it: #{text}" do
        expect(refused(reply(text))).to eq("Rozetka does not allow \"#{fragment}\". Change the text and send it again.")
        expect(refused(reply(text), 'uk')).to eq("Rozetka не дозволяє «#{fragment}». Змініть текст і надішліть ще раз.")
      end
    end

    it 'leaves as it is written with the numbers of a parcel and of an order, a dash, an emoji and a price' do
      text = "Доброго дня! Посилка 20450123456789, замовлення №345678901 - вже в дорозі – 1 299,00 грн.\nДякуємо \u{1F60A}"

      expect(left(reply(text))).to eq(text)
    end

    it 'does not leave with a file, and says what to do' do
      message = reply('Ось фото')
      message.attachments.new(account_id: account.id, file_type: :image)
             .file.attach(io: StringIO.new("\x89PNG\r\n\x1A\n".b), filename: 'lamp.png', content_type: 'image/png')
      message.save!

      expect(refused(message)).to eq('Files cannot be sent to Rozetka from the helpdesk yet. Nothing was sent. Send the text without the file, ' \
                                     'or answer on Rozetka.')
      expect(refused(message, 'uk')).to eq('Надсилати файли на Rozetka з хелпдеску поки не можна. Нічого не надіслано. Надішліть текст без файлу ' \
                                           'або дайте відповідь на Rozetka.')
    end
  end

  describe "the AI agent's reply" do
    {
      'Ціна = 100 грн' => 'Ціна – 100 грн', 'Ціна=100 грн' => 'Ціна – 100 грн', 'Лампа + абажур' => 'Лампа плюс абажур',
      'Вага < 5 кг' => 'Вага менше 5 кг', 'Вага > 5 кг' => 'Вага більше 5 кг',
      'Кошик -> Оплата' => 'Кошик – Оплата', 'Кошик => Оплата' => 'Кошик – Оплата',
      'Київ <-> Львів' => 'Київ – Львів', 'Від >= 5 кг' => 'Від не менше 5 кг', 'До <= 5 кг' => 'До не більше 5 кг',
      'Можна <b>забрати</b> завтра' => 'Можна забрати завтра', 'Ширина &lt; 5 см' => 'Ширина менше 5 см',
      'Посилка 20450123456789, замовлення №345678901' => 'Посилка 20450123456789, замовлення №345678901'
    }.each do |text, expected|
      it "leaves as \"#{expected}\" for \"#{text}\"" do
        expect(left(reply(text, sender: bot))).to eq(expected)
      end
    end

    it 'leaves without an address and a phone number, and with the rest of its words' do
      text = '**Готово!** Дивіться [сторінку](https://example.com/lamp) або https://example.com/x. Телефонуйте 067 123 45 67. Чекаємо на вас'
      said = left(reply(text, sender: bot))

      expect(said).to start_with('Готово! Дивіться сторінку').and(end_with('Чекаємо на вас'))
      expect(said).not_to match(/example|067|\*/)
    end

    it 'does not leave when nothing else was in it' do
      expect(refused(reply('https://example.com/lamp', sender: bot)))
        .to eq('Nothing is left to send: Rozetka does not allow what the reply had. Write a new text.')
    end
  end

  # Nobody is there to write it anew.
  it 'takes a phone number out of a greeting, and lets the rest leave' do
    shop.inbox.update!(greeting_enabled: true, greeting_message: 'Вітаємо! Наш телефон 067 123 45 67. Відповімо за годину')
    MessageTemplates::Template::Greeting.new(conversation: conversation).perform

    said = left(conversation.messages.template.sole)

    expect(said).to start_with('Вітаємо!').and(end_with('Відповімо за годину'))
    expect(said).not_to include('067')
  end

  it 'says of a blocked reply who did not let it through, in both languages' do
    said = lambda do |status, locale|
      reason = described_class::Moderation.of(status).reason
      Inclamo::Marketplaces::NotSent.new(:blocked, platform: described_class.title, reason: reason).sentence(locale)
    end

    expect(said.call(4, 'en')).to eq('Rozetka blocked this reply: the automatic check did not let it through. Write a new text.')
    expect(said.call(2, 'en')).to eq('Rozetka blocked this reply: a moderator did not let it through. Write a new text.')
    expect(said.call(4, 'uk')).to eq('Текст цієї відповіді заблоковано на Rozetka: його не пропустила автоматична перевірка. Напишіть новий текст.')
    expect(said.call(2, 'uk')).to eq('Текст цієї відповіді заблоковано на Rozetka: його не пропустив модератор. Напишіть новий текст.')
  end
end
