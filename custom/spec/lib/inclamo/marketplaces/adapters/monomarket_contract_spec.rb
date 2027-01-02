# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/monomarket_requests')

# What the engine relies on when it reads and answers the support requests of
# monomarket. Every number, text and key is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Monomarket do
  include MonomarketRequests

  let(:connection) { build(:inclamo_marketplace_connection, platform: 'monomarket', credentials: { 'token' => 'monomarket-key-for-specs' }) }

  around { |example| with_modified_env(INCLAMO_MARKETPLACE_MONOMARKET_URL: MonomarketRequests::ADDRESS, INCLAMO_E2E: nil) { example.run } }

  before { stub_monomarket }

  def answer_of(how)
    { wrong_key: problem(401), no_right: problem(403), throttled: problem(429), refused: problem(422), broken: problem(503),
      silent: Net::ReadTimeout, nonsense: { status: 200, body: '<html>Sign in</html>' } }.fetch(how)
  end

  it_behaves_like 'a marketplace adapter that reads' do
    # More than a page of messages, and more than a page of requests.
    let(:page_size) { 130 }

    # The request last written into comes first, as in monomarket's list.
    def platform_holds(messages)
      numbered = messages.map.with_index(1) { |one, n| [one[:dialog], message(n, one[:at], text: one[:text])] }
      requests = numbered.group_by(&:first).map { |word, rows| ticket(dialog_id(word), messages: rows.map(&:last)) }
      tickets.replace(requests.sort_by { |one| -one[:messages].last[:id].to_i })
    end

    def dialog_id(word)
      "request-#{word}"
    end

    def platform_answers(how)
      %i[list request].each { |call| next_answers[call] << answer_of(how) }
    end
  end

  it_behaves_like 'a marketplace adapter that sends' do
    let(:dialog) { build(:inclamo_marketplace_thread, connection: connection, kind: 'support', external_id: '3415872') }

    # Of every message that is sent.
    def platform_takes(how)
      return if how == :message

      5.times { next_answers[:send] << answer_of(how) }
    end

    # The spec counts what is sent; the helper's own `asked` holds every call.
    def asked
      super.count { |one| one[:call] == :send }
    end

    def shown(unit)
      files = unit.files.map.with_index { |file, n| { filename: file.name, contentType: file.content_type, url: "https://files.example/#{n}" } }
      row = message('sent-1', Time.current, sender: 'MERCHANT', authorName: 'Seller API', text: unit.text, attachments: files)
      described_class::Entry.new(row.deep_stringify_keys).message(Time.current)
    end
  end
end
