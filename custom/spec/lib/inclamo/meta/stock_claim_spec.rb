# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta::StockClaim do
  let(:variants) { [[%w[42 Brown], true], [%w[42 Black], false], [%w[43 Brown], true], [%w[44 Black], false], [%w[42 Темно-синій], false]] }
  let(:options) { [{ name: 'Size', values: %w[42 43] }, { name: 'Color', values: %w[Brown] }] }

  def facts(**said)
    Inclamo::Meta::PostFacts.new(product: { title: 'Winter boots', url: nil, price: '99.00', currency: 'EUR', available: true, options: options,
                                            variants: variants }.merge(said))
  end

  def answers(texts, facts = self.facts, **)
    texts.index_with { |text| described_class.right?(text, facts, **) }
  end

  it 'takes a product for what it is as a whole' do
    there = ['Yes, in stock', 'It is available', 'Так, є в наявності', 'Да, есть в наличии']
    gone = ['Sorry, sold out', 'It is out of stock', 'It is no longer available', "They aren't in stock now", 'Їх немає в наявності',
            'Уже розпродано', 'В наявності вже немає', 'Их нет в наличии', 'Закончились']

    all = facts(variants: variants.select(&:last))
    expect(answers(there + gone, all).values).to eq(([true] * there.size) + ([false] * gone.size))
    expect(answers(there + gone, facts(available: false)).values).to eq(([false] * there.size) + ([true] * gone.size))
    # Which one is meant, when only some of them can be bought?
    expect(answers(there + gone).values.uniq).to eq([nil])
    expect(answers(['Thank you!']).values).to eq([true])
  end

  it 'takes a value that is named for what that one is' do
    expect(answers(['Size 42 is available', 'Size 42 in brown is in stock', '42 and 43 are in stock', 'Size 44 is sold out',
                    '44? Sorry, sold out', '42? Yes, in stock', '42 is in stock, 44 is sold out',
                    '42 is available but 44 is sold out', 'Black is sold out in 42']).values.uniq).to eq([true])
    expect(answers(['Size 44 is available', '42 in black is available', '42 and 44 are in stock', 'Size 43 is sold out',
                    'Темно-сині є в наявності']).values.uniq).to eq([false])
  end

  it 'does not guess what is said of which, nor of what the store has not told' do
    expect(answers(['42 is available and 44 is sold out', '44, 42 are in stock', 'In stock in brown, black and 43', '44? Yes, in stock']).values.uniq)
      .to eq([nil])
    expect(answers(['Size 42 is available'], facts(variants: nil)).values).to eq([nil])
  end

  it 'reads more widely what nobody will look at' do
    all = facts(variants: variants.select(&:last))
    expect(answers(['Yes, 42!', 'We have it in 43', 'Так, маємо', 'Є 42 розмір', 'Є питання? Пишіть'], all, widely: true).values.uniq).to eq([true])
    expect(answers(['Немає', 'We do not have it', 'Нет'], all, widely: true).values.uniq).to eq([false])
    expect(answers(['Yes, 44!', 'We have it in 44'], widely: true).values.uniq).to eq([false])
    nothing = Inclamo::Meta::PostFacts.new
    expect(answers(['We have it', 'Є на складі', 'Есть 42 размер'], nothing, widely: true).values.uniq).to eq([nil])
    expect(answers(['If you have questions, write to us', 'Якщо у вас є питання, пишіть'], nothing, widely: true).values.uniq).to eq([true])
  end
end
