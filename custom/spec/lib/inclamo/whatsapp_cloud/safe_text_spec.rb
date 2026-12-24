# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WhatsappCloud::SafeText do
  def clean(text, channel = nil, **)
    described_class.call(text, channel, **)
  end

  it 'leaves an ordinary sentence of Meta as it is' do
    text = '(#131031) Business Account locked. Phone number id 600700800900100, trace AbC_1x2, message wamid.HBgMMzgwNTAxMjM0NTY3FQIAERgS'

    expect(clean(text)).to eq(text)
  end

  it 'cuts whatever looks like a token or a secret, whoever it belongs to' do
    {
      'Error for EAAGm0PX4ZCpsBAKZC-x_9 here' => 'Error for [FILTERED] here',
      'IGAAabcdefgh1234' => '[FILTERED]',
      "Authorization: Bearer abc.def-1\n" => "Authorization: Bearer [FILTERED]\n",
      '900000000000001|abcdefghijklmnop' => '[FILTERED]',
      "secret #{'0a' * 16}, proof #{'0b' * 32}" => 'secret [FILTERED], proof [FILTERED]',
      'GET https://graph.facebook.com/v14.0/1/phone_numbers?fields=id&access_token=x%20y&limit=1' =>
        'GET https://graph.facebook.com/v14.0/1/phone_numbers?fields=id&access_token=[FILTERED]&limit=1',
      '{"api_key":"short","a":1}' => '{"api_key":"[FILTERED]","a":1}',
      '{"app_secret" => "short"}' => '{"app_secret" => "[FILTERED]"}'
    }.each { |text, safe| expect(clean(text)).to eq(safe) }
  end

  it "cuts a token with a character no address can hold, as Ruby's error names it" do
    error = begin
      HTTParty.get("https://graph.facebook.com/v14.0/1/message_templates?access_token=EAAG\u200BSECRET")
    rescue URI::InvalidURIError => e
      e.message
    end

    expect(error).to include('SECRET')
    expect(clean(error)).not_to include('SECRET')
  end

  it "cuts the channel's own secrets in every form, even when they have no shape of their own" do
    config = { api_key: 'my key/1', app_secret: "s3cret-\u0457", verification_pin: 482_913, phone_number_id: '14829135' }
    channel = build(:channel_whatsapp, business_management_token: 'management token', provider_config: config)

    expect(clean("my key/1 my+key%2F1 my%20key%2F1 s3cret-\u0457 #{"s3cret-\u0457".inspect} management token", channel))
      .to eq('[FILTERED] [FILTERED] [FILTERED] [FILTERED] "[FILTERED]" [FILTERED]')
    expect(clean('PIN 482913 of number 14829135', channel)).to eq('PIN [FILTERED] of number 14829135')
  end

  it 'cuts secrets no channel holds yet' do
    expect(clean('no such token: my-new-token', also: ['my-new-token', nil])).to eq('no such token: [FILTERED]')
  end

  it 'takes anything for a text' do
    expect(clean(nil)).to eq('')
    expect(clean(StandardError.new('EAAGm0PX4ZCpsBAKZC').message.b)).to eq('[FILTERED]')
    expect(clean("bad \xFF byte")).to eq("bad \uFFFD byte")
    expect(clean('text', build(:channel_whatsapp, provider_config: {}))).to eq('text')
  end
end
