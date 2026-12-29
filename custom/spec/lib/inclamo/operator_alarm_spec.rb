# frozen_string_literal: true

require 'rails_helper'

# One line for the operator's chat, once in a while for one reason, and always
# in the log.
RSpec.describe Inclamo::OperatorAlarm do
  let(:webhook) { 'https://chat.example.test/hooks/token-of-the-webhook' }
  let(:reason) { 'a_reason_of_the_specs' }
  let(:text) { 'Something the operator should know today.' }
  let(:key) { "INCLAMO_OPERATOR_ALARM::#{reason}" }

  around { |example| with_modified_env(ALERT_WEBHOOK_URL: webhook) { example.run } }

  before { allow(Rails.logger).to receive(:error) }

  after { [key, "#{key}_too"].each { |one| Redis::Alfred.delete(one) } }

  def raise_alarm(**)
    described_class.raise_once(reason, text, **)
  end

  def logged(outcome)
    "[inclamo alarm] #{reason}: #{text} (#{outcome})"
  end

  it 'posts the line as the host\'s scripts do, and says that it did' do
    post = stub_request(:post, webhook).with(body: { text: text }.to_json, headers: { 'Content-Type' => 'application/json' })

    expect(raise_alarm).to be(true)

    expect(post).to have_been_requested.once
    expect(Rails.logger).to have_received(:error).with(logged('posted')).once
  end

  it 'posts one line a day for one reason, and one for another' do
    post = stub_request(:post, webhook)

    expect([raise_alarm, raise_alarm, described_class.raise_once("#{reason}_too", text)]).to eq([true, false, true])

    expect(post).to have_been_requested.twice
    expect(Rails.logger).to have_received(:error).with(logged('posted_before')).once
    expect(Redis::Alfred.ttl(key)).to be_between(1.day.to_i - 60, 1.day.to_i)
  end

  it 'keeps quiet for as long as it is told to' do
    stub_request(:post, webhook)

    raise_alarm(every: 10.minutes)

    expect(Redis::Alfred.ttl(key)).to be_between(9.minutes.to_i, 10.minutes.to_i)
  end

  it 'leaves the line in the log of an installation without a webhook, and can post it once there is one' do
    [nil, ' '].each do |nothing|
      with_modified_env(ALERT_WEBHOOK_URL: nothing) { expect(raise_alarm).to be(false) }
    end
    expect(Rails.logger).to have_received(:error).with(logged('no_webhook')).twice

    stub_request(:post, webhook)
    expect(raise_alarm).to be(true)
  end

  it 'fails nobody when the webhook does not take the line, and tries again the next time' do
    [-> { stub_request(:post, webhook).to_timeout }, -> { stub_request(:post, webhook).to_raise(Errno::ECONNREFUSED) },
     -> { stub_request(:post, webhook).to_return(status: 500) }, -> { stub_request(:post, webhook).to_return(status: 302, headers: { 'Location' => '/' }) }]
      .each do |failure|
        failure.call
        expect(raise_alarm).to be(false)
      end
    expect(Rails.logger).to have_received(:error).with(logged('not_posted')).exactly(4).times

    stub_request(:post, webhook)
    expect(raise_alarm).to be(true)
  end

  it 'fails nobody with an address that does not read, or without Redis' do
    ['not an address', 'ftp://chat.example.test/', 'https://exa mple.test'].each do |address|
      with_modified_env(ALERT_WEBHOOK_URL: address) { expect(raise_alarm).to be(false) }
    end

    allow(Redis::Alfred).to receive(:set).and_raise(Redis::CannotConnectError)
    expect(raise_alarm).to be(false)
    expect(Rails.logger).to have_received(:error).with(logged('not_posted')).exactly(4).times
  end

  it 'writes the webhook\'s address into no line, and cuts a long text' do
    post = stub_request(:post, webhook).with { |request| JSON.parse(request.body)['text'].length == 1500 }

    expect(described_class.raise_once(reason, 'x' * 2000)).to be(true)

    expect(post).to have_been_requested.once
    expect(Rails.logger).to have_received(:error).with(satisfy { |line| line.exclude?('chat.example.test') && line.exclude?('token-of-the-webhook') })
  end
end
