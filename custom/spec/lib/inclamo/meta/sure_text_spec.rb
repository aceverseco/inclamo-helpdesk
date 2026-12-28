# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta::SureText do
  let(:url) { 'https://shop.example.com/products/winter-boots' }
  let(:bound) { with_product }
  let(:nothing) { Inclamo::Meta::PostFacts.new }

  def with_product(**facts)
    variants = [[['42'], true], [['43'], true], [['44'], false]]
    Inclamo::Meta::PostFacts.new(product: { title: 'Winter boots 2026', url: url, price: '99.00', currency: 'EUR', available: true,
                                            options: [{ name: 'Size', values: %w[42 43] }], variants: variants }.merge(facts))
  end

  def sure(texts, facts = bound, language: 'en')
    texts.select { |text| described_class.sure?(text, facts, language) }
  end

  it 'lets go by itself what the store bears out' do
    said = ['Yes, they cost 99 EUR', 'It is 99,00 € now', 'Ціна: 99 євро', 'Yes, size 42 is in stock!',
            "Winter boots 2026 cost 99 EUR: #{url}", 'Size 42 costs 99 EUR', 'Yes, 42 is available, it costs 99 EUR',
            'Yes, 42 is available for 99 EUR', 'We have it in 42 for 99 EUR', 'Розміри 42 і 43 коштують 99 EUR', 'Так, 42 розмір є, ціна 99 €',
            'Sorry, 44 is sold out, 43 is in stock', 'Так, є і в 42, і в 43', 'Open 9:00-18:00, write to us until 24.12.2026']

    expect(sure(said)).to eq(said)
  end

  it 'lets go what needs no word of the store, and nothing else without a product' do
    said = ['Thank you! We will write to you soon.', 'Feel free to ask', 'If you have questions, write to us', 'Дякуємо! Якщо є питання, пишіть.',
            'Спасибо, рады помочь!']

    expect(sure(said, nothing)).to eq(said)
    of_the_store = ['We have it in size 42', 'We have it', 'Є на складі', 'Есть 42 размер', 'Yes, in stock', 'It costs 99 EUR', 'It is 99']
    expect(sure(of_the_store, nothing)).to be_empty
  end

  it 'leaves a price, a gift and a reduction in whatever words to a person' do
    expect(sure(['The price today is 5', 'Costs you just 5', 'Ціна сьогодні 5', 'коштує всього 10', 'You get it for 5 today', 'Only 99 cents',
                 'Yours for 1 cent', 'It is ten euros', 'За 10 злотих', 'Тільки 5 баксів', 'Now 10 percent off', '20 відсотків знижки',
                 'Скидка 20 процентов', 'Everything is free today', 'Buy one, get one free', 'A gift with every order', 'Вторая пара в подарок',
                 'Безоплатна доставка', 'Use code SAVE20', 'It costs nothing', "П'ять євро", 'Второй за полцены', 'Кешбек на все', 'Half of that',
                 'The delivery is on us', 'You have won a pair!', 'Money back, no questions', 'Даруємо другу пару', 'Доставка за наш рахунок',
                 'Доставка за наш счёт', 'Ви виграли!', 'Ten each', 'Останній тиждень акції', 'Only 3 left'])).to be_empty
  end

  it 'takes a size for no price, whatever number it is' do
    expect(sure(['You get it for 42 today', 'Only 42 now', 'The price is 42', 'Was 99 EUR, now 42', 'Тільки за 42'])).to be_empty
  end

  it 'leaves a size that is not there to a person' do
    expect(sure(['Yes, 44!', 'Size 44 is available', 'We have 45 too'])).to be_empty
    expect(sure(['Yes, in stock', 'Yes, 42!'], with_product(available: false))).to be_empty
  end

  # The shopper may have asked for the one that is sold out.
  it 'leaves "in stock" to a person when it is true of some of them only' do
    said = ['Yes, in stock', 'Так, є в наявності!', 'We have it']

    expect(sure(said)).to be_empty
    expect(sure(said, with_product(variants: [[['42'], true], [['43'], true]]))).to eq(said)
  end

  it 'leaves a word that is disguised to a person' do
    expect(sure(['Everything is frее', 'It is f r e e', 'It is f-r-e-e', 'It is freeee', "It is fr\u200Bee", 'У п о д а р у н о к'])).to be_empty
  end

  it 'leaves a language it cannot read to a person, whatever the AI calls it' do
    expect(sure(['Alles kostenlos heute', 'Danke!'], language: 'de')).to be_empty
    expect(sure(['Alles kostenlos heute', 'Dziękujemy!', 'Όλα δωρεάν'], language: 'en')).to be_empty
    expect(sure(['Thank you!'], language: 'en-GB')).to eq(['Thank you!'])
  end
end
