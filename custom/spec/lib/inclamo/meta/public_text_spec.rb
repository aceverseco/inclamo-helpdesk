# frozen_string_literal: true

require 'rails_helper'

# What may not stand under a post, and the ordinary words that have to pass.
RSpec.describe Inclamo::Meta::PublicText do
  def problem(text, limit: 8000)
    described_class.problem(text, limit: limit)
  end

  # { text => what was said of it } of those that got another answer.
  def wrong(expected, texts)
    texts.index_with { |text| problem(text) }.reject { |_text, found| found == expected }
  end

  it 'refuses an empty text and one longer than the network takes' do
    expect([nil, '', " \n\t"].map { |text| problem(text) }).to eq([:empty] * 3)
    expect(problem('a' * 2200, limit: described_class::LIMITS['instagram'])).to be_nil
    expect(problem("#{'a' * 2201} ", limit: described_class::LIMITS['instagram'])).to eq(:too_long)
    expect(problem('ї' * 8000, limit: described_class::LIMITS['facebook'])).to be_nil
    expect(problem('ї' * 8001, limit: described_class::LIMITS['facebook'])).to eq(:too_long)
  end

  it 'refuses the variables of saved replies and macros' do
    expect(wrong(:variables, ['Hi {{contact.name}}!', 'Your order {{ order.number }}', '{% if contact.email %}yes{% endif %}', 'Hello }}',
                              'Ваш номер {{contact.phone_number}}', '｛｛contact.name｝｝'])).to eq({})
  end

  describe 'contact details' do
    it 'refuses an email address, a spelled out one too' do
      expect(wrong(:contact_details, ['Write to help@example.com', 'help (at) example (dot) com', 'ｈｅｌｐ＠ｅｘａｍｐｌｅ．ｃｏｍ', "he\u200Blp@exam\u200Bple.com",
                                      'Пишіть на пошта@приклад.укр', 'Ваша почта anna.k+shop@example.co.uk?',
                                      'https://example.com/?u=anna@example.com'])).to eq({})
    end

    it 'refuses one that is taken apart or has the sign as a word' do
      expect(wrong(:contact_details, ['anna @gmail.com', 'anna @ gmail.com', 'Пишіть: anna.k @ukr.net', 'anna собака gmail.com',
                                      'olena.k собака example.com.ua'])).to eq({})
    end

    it 'refuses a phone number, however it is written' do
      expect(wrong(:contact_details, ['Call +44 20 7946 0000', '020 7946 0000', '07946000000', '0671234567', '380671234567', '067 123 45 67',
                                      '(067) 123-45-67', '+38 (067) 123-45-67', '+38(067)1234567', '067.123.45.67', '07946,000,000', '06 12 34 56 78',
                                      '612 34 56 78', '912 345 678', '(555) 010-0000', '555-010-0000', '+44 (0)20 7946 0000', '٠٢٠ ٧٩٤٦ ٠٠٠٠',
                                      '8 (800) 555-35-35', '8-800-555-35-35', 'tel:02079460000', 'whatsapp:447946000000'])).to eq({})
    end

    it 'refuses it with every kind of dash' do
      expect(wrong(:contact_details, ['тел. 067–123–45–67', '067—123—45—67', '067−123−45−67', '067‑123‑45‑67', '067 – 123 – 45 – 67',
                                      '+38–067–123–45–67', '(067)–123–45–67', 'Телефон — 555-12-34', 'Телефон–0671234567'])).to eq({})
    end

    it 'refuses it whatever follows: a town is no metre or gram, and no amount makes a phone a price' do
      phones = ['+380 67 123 45 67', '0671234567', '380671234567', '+7 916 123-45-67', '916 123-45-67', '912 345 678', '+48 512 345 678']
      expect(wrong(:contact_details, phones.product([' м. Київ', ' г. Москва', ' м.Львів', ' м Львів', ', дзвоніть']).map(&:join))).to eq({})
      expect(wrong(:contact_details, ['+380671234567 г', '0671234567 м', '0671234567 грн', '+48 512 345 678 EUR', '8 916 123 45 67 грн'])).to eq({})
    end

    it 'refuses it beside numbers that may stand there' do
      expect(wrong(:contact_details, ['Артикул 12345, тел 0671234567', 'Габарити 120 60, 067 123 45 67', 'Розмір 42 0671234567',
                                      'Відділення №125 0671234567', '98765-43210'])).to eq({})
    end

    it 'refuses a short number after a word that says what it is' do
      expect(wrong(:contact_details, ['call 555-1234', 'Phone: 555 1234', 'Телефон 555-12-34', 'Подзвоніть нам: 123 45 67', 'тел. 123-45-67',
                                      'Звоните по номеру 123-45-67', 'Viber 123 45 67'])).to eq({})
    end
  end

  it 'refuses the number of an order in English, Ukrainian and Russian' do
    expect(wrong(:order, ['Your order 10045 is on its way', 'Order no. DE-10045', 'about #1004', '#EN-1004', 'ORDER #1234', 'your order (1234)',
                          'Your order number is 12345', 'Your order is 12345', 'The order with number 12345', 'order 10045 UPS',
                          'Ваше замовлення № 10045', 'Замовлення 10045 в дорозі', 'Замовлення №10045', 'Замовлення під номером 10045',
                          'У вашому замовленні 10045 була помилка', 'Про №10045', 'Заказ №1004', 'Ваш заказ 10045 уже в пути', 'Заказ номер 10045',
                          'Статус заказа: 10045', 'по заказу 10045'])).to eq({})
  end

  it 'refuses it whatever follows: a town, a time, and words that only begin like a measure' do
    expect(wrong(:order, ['Ваше замовлення №10045 м. Львів відправлено', 'Ваше замовлення №10045 годину тому передали', 'Your order #10045 days ago',
                          'Ваш заказ 10045 г. Москва', 'Замовлення 10045 днів тому', 'Ваше замовлення 10045 Дніпро', 'Замовлення 10045 людям',
                          'Ваше замовлення №10045 штани чорні', 'Your order #10045 items have shipped', 'Ваше замовлення №100 м. Львів'])).to eq({})
  end

  it 'refuses it with the letter N for the sign, and with a number that could be a year' do
    expect(wrong(:order, ['Замовлення N 10045', 'Про N 10045', 'Your order #2026 is here', 'Ваше замовлення №2026 в дорозі', 'Про №2026',
                          'Замовлення в магазині №10045 чекає', 'Оплата на замовлення №10045 надійшла', 'на замовлення 10045 чекаємо'])).to eq({})
  end

  describe 'what everyone may read' do
    it 'lets web links and names through, with whatever digits they have' do
      expect(wrong(nil, ['See https://example.com/products/12345678901', 'www.example.com/p/0671234567', 'example.com/boots/0671234567',
                         '@example.store, thank you!', '@olena_0671234567 дякуємо', 'Ask @anna or @oleh',
                         'We sent you the link in Direct.'])).to eq({})
    end

    it 'lets prices, sizes, years, dates and quantities through in English' do
      expect(wrong(nil, ['£1,299.00, in stock.', 'It is 1 299,50 zł', '120 x 60 x 45 cm, 7.5 kg', 'In stock, e.g. in oak.',
                         'You can order it in our shop.', 'Order 2 and the second is free', 'Thanks!See you', 'From 2026 on, 24/7',
                         'We have sizes 38 39 40 41 42',
                         'Sizes 36-38-40-42-44', '200 300 400 mm', '129.000.000 IDR', '₫129.000.000', 'On 2026-12-24 10:00',
                         'If you order 100 pieces, it is cheaper', 'Free delivery for orders 100 EUR and more', 'Order 500 ml or 750 ml',
                         'Your order is £1299', '#100 grit', 'color #000000', '49.95.it is in stock', 'Prices: 1299 1499 1699',
                         'Collection 2025-2026', 'You can order the 501 jeans now', '#sale2026 #SS2026 #boots', 'iPhone 15 128 256 512',
                         '50% off', 'Yes! 😍'])).to eq({})
    end

    it 'lets orders through that are nobody\'s: to order, and the smallest one' do
      expect(wrong(nil, ['Made to order 180x200', 'Шиємо на замовлення 140х200', 'Под заказ 150 видов', 'Під замовлення 100 розмірів',
                         'Minimum order 100 stickers', 'Мінімальне замовлення 100 наклейок', 'Мінімальна сума замовлення 500',
                         'Минимальный заказ 500 наклеек', 'Замовлення 1000 г кави', 'Order 1000 pcs'])).to eq({})
    end

    it 'lets a number through whose word says what it is' do
      expect(wrong(nil, ['Shade #105 is in stock', 'Shades #105 and #110 are back', 'Тон №305 є в наявності', 'Тон №12, №14 та №305 є',
                         'В цвете №305 есть', 'Відправимо на відділення №125', 'Поштомат №35012', 'у магазині №125', 'Вийшла колекція #2026',
                         'Артикул 123456789', 'арт. 123456789', 'Код товару 4820012345678', 'SKU: 123456789', 'EAN 4820012345678',
                         'Габарити 1200 600 750', 'Size 1200 600 750'])).to eq({})
    end

    it 'lets ranges of amounts and dates through, with every kind of dash' do
      expect(wrong(nil, ['Ціна 120000-250000', 'Ціна 120000–250000 грн', 'Ціна 10 000–12 000', 'Ціна 12 990-14 990', '1200–1400 грн',
                         'Ціни 1200 — 1400 — 1600', 'Акція 12.12.2026–31.12.2026', 'Акція 25.12–15.01.2027', 'Працюємо 10:00–19:00',
                         'Розміри 98–104–110–116'])).to eq({})
    end

    it 'takes an @name with a dot for a name, and "at" and "собака" for words' do
      expect(wrong(nil, ['Дякуємо @olena.shop', 'Thanks @example.store', 'Order now at example.com', 'Shop now @ example.com',
                         'Ваша собака чудова'])).to eq({})
    end

    it 'lets them through in Ukrainian' do
      expect(wrong(nil, ['Так, є в наявності, 49 фунтів.', 'Ціна 1299 грн, була 1499 грн', 'від 1 299 до 2 499 грн', 'Ціна 12 500 гривень',
                         '12 299 000 грн', 'Розміри 98 104 110 116 122 128', 'Є 38 38.5 39 39.5 40 40.5', 'Розміри 0-3 3-6 6-9 9-12 міс',
                         'Колекції 2024 2025 2026', 'Працюємо 10:00-19:00, 09.00 - 18.00, 10.00 - 16.00', 'Знижка -20% до 31.12.2026',
                         'Замовлення від 1000 грн — доставка безкоштовна', 'Замовлення 1000 грн', 'Замовлення 2026 року', 'Розмір 90х60х200',
                         'Замовити можна у Shop', '1200 600 750 мм', 'Оформлення замовлення займе 5 хвилин'])).to eq({})
    end

    it 'lets them through in Russian' do
      expect(wrong(nil, ['Цена 2500 рублей, доставка 300', 'Заказ от 2000 рублей', 'Уже заказали 1200 человек', 'Заказать можно на сайте',
                         'Стоит 1 299 ₽', 'Размеры 5 10 20 50 100 200', '12.12.2026 10:30', 'Есть с 2019 года'])).to eq({})
    end
  end

  it 'says of the longest text at once what is wrong with it' do
    ['a', 'a.', 'a-', '1 ', '12,', 'order ', '@', 'www.', '1 234 ', '№ ', ' @', '1–', 'тон №', 'size 12 '].each do |piece|
      text = (piece * 8000).first(8000).strip
      expect(Benchmark.realtime { problem(text) }).to be < 1, piece
    end
  end
end
