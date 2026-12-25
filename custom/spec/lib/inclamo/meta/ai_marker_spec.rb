# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta::AiMarker do
  it 'is in the language of the text, and in English for the languages it is not translated into' do
    found = ['en', 'uk', 'uk-UA', 'UK', 'de', 'ukr', '', nil].index_with { |language| described_class.in(language) }

    expect(found.select { |_, marker| marker == '(ШІ-асистент)' }.keys).to eq(%w[uk uk-UA UK])
    expect(found.values.uniq).to contain_exactly('(AI assistant)', '(ШІ-асистент)')
  end

  it 'stands once at the end, whatever somebody has written there' do
    texts = ['Yes, 99 EUR', "  Yes, 99 EUR \n", 'Yes, 99 EUR (AI assistant)', 'Yes, 99 EUR(ai assistant) (ШІ-асистент) (AI assistant) ']

    expect(texts.map { |text| described_class.add(described_class.strip(text), 'en') }.uniq).to eq(['Yes, 99 EUR (AI assistant)'])
  end

  it 'leaves the same words alone anywhere else, and nothing where there was nothing else' do
    expect(described_class.strip('Our (AI assistant) says yes')).to eq('Our (AI assistant) says yes')
    expect([' (AI assistant)', nil].map { |text| described_class.strip(text) }).to eq(['', ''])
  end
end
