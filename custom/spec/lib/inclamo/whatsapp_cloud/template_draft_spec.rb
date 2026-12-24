# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WhatsappCloud::TemplateDraft do
  def draft(**facts)
    described_class.new(name: 'order_shipped', language: 'en', category: 'UTILITY', body: 'Your order is on its way.', samples: [], **facts)
  end

  def refusal(**)
    draft(**)
    nil
  rescue Inclamo::WhatsappCloud::Templates::Refused => e
    e.code
  end

  it 'writes the request as Meta documents it' do
    expect(draft.payload).to eq(name: 'order_shipped', language: 'en', category: 'UTILITY',
                                components: [{ type: 'BODY', text: 'Your order is on its way.' }])

    with_variables = draft(language: 'pt_BR', category: 'MARKETING', samples: [' Anna ', '#1001'],
                           body: " Hello {{1}},\r\norder {{2}} is ready. Bye {{1}}!\n")
    expect(with_variables.payload).to eq(
      name: 'order_shipped', language: 'pt_BR', category: 'MARKETING',
      components: [{ type: 'BODY', text: "Hello {{1}},\norder {{2}} is ready. Bye {{1}}!", example: { body_text: [['Anna', '#1001']] } }]
    )
  end

  it 'takes only a name Meta takes, and none of the satisfaction survey' do
    expect(refusal(name: 'a')).to be_nil
    expect(refusal(name: '1_a' * 170)).to be_nil

    ['', nil, 5, ['a'], { a: 1 }, 'Order', 'order shipped', 'order-shipped', "order\n", 'замовлення', 'a' * 513,
     'customer_satisfaction_survey', 'customer_satisfaction_survey_7_1'].each do |name|
      expect(refusal(name: name)).to eq('invalid_name'), name.inspect
    end
  end

  it 'takes only the shape of a language code and the two categories' do
    %w[en uk pt_BR fil prs_AF].each { |language| expect(refusal(language: language)).to be_nil, language }
    ['', nil, 'EN', 'en-US', 'en_us', 'english', "en\n", ['en']].each { |language| expect(refusal(language: language)).to eq('invalid_language') }

    expect(refusal(category: 'MARKETING')).to be_nil
    ['', nil, 'utility', 'AUTHENTICATION', ['UTILITY']].each { |category| expect(refusal(category: category)).to eq('invalid_category') }
  end

  it 'takes only a text of 1024 characters with its variables in order and away from the ends' do
    expect(refusal(body: 'ї' * 1024)).to be_nil
    expect(refusal(body: 'One {brace} is a text')).to be_nil

    ['', " \n", nil, 5, ['text'], 'a' * 1025, "Hello\0there",
     '{{1}}, your order is ready', 'Your order is {{1}}', "Your order is {{1}} \n",
     'Hello {{2}}, welcome', 'Hello {{2}} and {{1}}, welcome', 'Hello {{1}} and {{3}}, welcome', 'Hello {{0}}, welcome', 'Hello {{01}}, welcome',
     'Hello {{name}}, welcome', 'Hello {{ 1 }}, welcome', 'Hello {{1}, welcome', 'Hello 1}}, welcome', 'Hello {{}}, welcome'].each do |body|
      expect(refusal(body: body, samples: ['Anna'])).to eq('invalid_body'), body.inspect
    end
  end

  it 'takes one sample for each variable' do
    body = 'Hello {{1}}, order {{2}} is ready.'
    expect(refusal(body: body, samples: %w[Anna 1001])).to be_nil

    [nil, [], ['Anna'], ['Anna', ''], ['Anna', ' '], ['Anna', nil], ['Anna', 1001], %w[Anna 1001 extra], 'Anna', { '1' => 'Anna' }, ["An\0na", '1']]
      .each { |samples| expect(refusal(body: body, samples: samples)).to eq('invalid_samples'), samples.inspect }

    expect(refusal(samples: nil)).to be_nil
    expect(refusal(samples: ['Anna'])).to eq('invalid_samples')
  end
end
