# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/olx_chats')

# What the engine relies on when it reads and answers the chats of OLX. Every
# number, name, text and token is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Olx do
  include OlxChats

  let(:connection) do
    build(:inclamo_marketplace_connection, :signed_in, credentials: { 'access_token' => 'olx-access-for-specs', 'refresh_token' => 'olx-refresh' })
  end

  around { |example| with_modified_env(INCLAMO_E2E: nil, OLX_UA_CLIENT_ID: '200001', OLX_UA_CLIENT_SECRET: 'olx-secret-for-specs') { example.run } }

  # OLX does not say at which end its lists of messages begin.
  %i[oldest newest].each do |first|
    context "with the #{first} message first" do
      let(:page_size) { 120 }

      before { olx_ways[:messages] = first }

      def dialog_id(word)
        "chat-#{word}"
      end

      def platform_holds(messages)
        olx_chats.clear
        stub_olx_chats
        messages.group_by { |one| one[:dialog] }.each_with_index do |(word, written), n|
          rows = written.map.with_index { |one, i| olx_message("#{word}-#{i}", one[:at], one[:text]) }
          olx_chat(dialog_id(word), *rows, buyer: 5100 + n, advert: 6100 + n)
        end
      end

      def platform_answers(how)
        OlxChats.forget_calls
        calls = stub_request(:get, %r{\A#{Regexp.escape(OlxChats::PARTNER)}/})
        case how
        when :wrong_key then calls.to_return(status: 401, body: { error: 'invalid_token' }.to_json)
        when :no_right then calls.to_return(status: 401, body: { error: 'insufficient_scope' }.to_json)
        when :throttled then calls.to_return(status: 429, headers: { 'Retry-After' => '30' })
        when :broken then calls.to_return(status: 500, body: '<html></html>')
        when :silent then calls.to_timeout
        when :nonsense then calls.to_return(status: 200, body: '<html>Sign in</html>')
        end
      end

      it_behaves_like 'a marketplace adapter that reads'
    end
  end

  it_behaves_like 'a marketplace adapter that sends' do
    let(:dialog) { build(:inclamo_marketplace_thread, connection: connection, external_id: 'chat-a') }
    let(:got) { [] }
    let(:call) { "#{OlxChats::PARTNER}/threads/chat-a/messages" }

    def olx_answers_sending(status: 200, body: '', headers: {})
      stub_request(:post, call).to_return do |request|
        got << request
        { status: status, body: body.is_a?(String) ? body : body.to_json, headers: headers }
      end
    end

    def platform_takes(how)
      case how
      when :message then olx_answers_sending(body: { data: { uuid: 'message-1' } })
      when :wrong_key then olx_answers_sending(status: 401, body: { error: 'invalid_token' })
      when :no_right then olx_answers_sending(status: 403, body: { error: { status: 403, title: 'Forbidden' } })
      when :throttled then olx_answers_sending(status: 429, headers: { 'Retry-After' => '30' })
      when :refused then olx_answers_sending(status: 400, body: { error: { status: 400, title: 'Bad Request' } })
      when :broken then olx_answers_sending(status: 502, body: '<html>Bad gateway</html>')
      when :nonsense then olx_answers_sending(body: '<html>Sign in</html>')
      when :silent then stub_request(:post, call).to_timeout
      end
    end

    def asked
      got.size
    end

    # As OLX's list of messages has it: the pictures under addresses of its own.
    def shown(unit)
      pictures = unit.files.map.with_index { |_file, n| { name: "picture-#{n}", url: "#{OlxChats::PARTNER}/attachments/#{n}" } }
      row = olx_message_row(olx_message('message-1', Time.current, unit.text, type: 'sent', attachments: pictures))
      described_class::Entry.new(row.deep_stringify_keys, OlxChats::KYIV).message(nil)
    end
  end
end
