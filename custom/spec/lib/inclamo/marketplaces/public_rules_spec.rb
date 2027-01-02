# frozen_string_literal: true

require 'rails_helper'

# What may not stand in an answer everybody reads, which of it is named, and the
# numbers a shop has to be able to write. The numbers of orders have the length
# Rozetka's have; all of them are made up.
RSpec.describe Inclamo::Marketplaces::PublicRules do
  let(:rules) { Inclamo::Marketplaces::Adapters::Rozetka.rules }

  # { text => what was said of it } of those that got another answer.
  def wrong(expected, texts)
    texts.index_with { |text| described_class.problem(text, rules)&.first }.reject { |_text, found| found == expected }
  end

  it 'names an order by its number, which is as long as a phone' do
    expect(wrong(:order, ['Замовлення 512345678 вже їде', '№512345678', '№ 512345678', 'Order 100200300 is on its way',
                          'Your order #512345678 is ready', 'Замовлення № 512345678, 28 грудня', 'Код замовлення: 512345678',
                          'Замовлення 1004 та замовлення 512345678', 'Ваш заказ 512345678 отправлен', 'Your order #100045 is ready',
                          'Замовлення 1004 чекає'])).to eq({})
  end

  it 'names a phone, also after the word of an order or of a code' do
    expect(wrong(:phone, ['Телефон 067 123 45 67', '0671234567', '380671234567', '+380671234567', 'Для замовлення 067 123 45 67',
                          'Замовлення: 0671234567', 'Замовлення за номером 380671234567', '№ 0671234567', 'Код 0671234567', 'Код: 380671234567',
                          'Код 067 123 45 67', 'Артикул 067-123-45-67', 'Модель 044 123 45 67', 'ГОСТ 067 123 45 67', 'ISO 0671234567',
                          'Call +15005550123', 'Call 500-555-0123'])).to eq({})
  end

  it 'names an email address and a link, with the address as it is written' do
    expect(wrong(:email, ['Write to shop@example.com', 'shop (at) example (dot) com'])).to eq({})
    expect(described_class.problem('See https://example.com/order/512345678', rules)).to eq([:link, 'https://example.com/order/512345678'])
    expect(described_class.problem('Дивіться магазин.укр', rules)).to eq([:link, 'магазин.укр'])
  end

  it 'names what is empty, too long or unfilled' do
    expect(['', 'a' * 2001, 'Hello {{ contact.name }}'].map { |text| described_class.problem(text, rules) })
      .to eq([[:empty], [:too_long], [:variables]])
    expect(described_class.problem('a' * 2000, rules)).to be_nil
  end

  it 'lets the number of a standard, a code and a model stand' do
    expect(wrong(nil, ['ГОСТ 30494-2011', 'За ГОСТ Р 50571.3-2009 і ДСТУ Б В.2.6-189:2013', 'ДСТУ EN 12464-1:2016', 'ISO 9001:2015',
                       'ISO/IEC 27001:2013', 'ТУ У 31.5-30216430-001:2005', 'Код: 440325200', 'код 440325200, колір білий', 'Код товару 440325200',
                       'Артикул 440325200', 'Артикул: 4820012345678', 'Модель 440325200', 'Лампа № 1004', '№ 2000', 'Відтінок № 12',
                       'Лампа №100450'])).to eq({})
  end

  it 'lets prices, sizes, dates and times stand' do
    expect(wrong(nil, ['Ціна 1 299 грн, розмір 40х60 см', 'It costs 12 500 UAH and weighs 2.5 kg', 'Доставка 28.12.2026 о 14:30, гарантія 24 місяці',
                       'Розміри 38 39 40 41', 'Світить 2700 K, 806 lm, 220-240 В', 'Мінімальне замовлення 100 шт', 'Yes, it is.'])).to eq({})
  end
end
