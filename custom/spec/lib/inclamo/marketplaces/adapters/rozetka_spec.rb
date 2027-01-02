# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/rozetka_chats')

# Rozetka as a platform, and what it says to a key. Every number, name and key
# is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  include_context 'with a shop on Rozetka'

  def check
    rozetka(:check).check
  end

  def message(author)
    Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: '1', author: author, text: 'Hello', label: nil, files: [], written_at: now,
                                                     edited_at: nil, delivery: nil, reason: nil, subject: nil)
  end

  it_behaves_like 'a marketplace adapter' do
    let(:opened_by_the_shop) { false }

    def platform_answers(how)
      case how
      when :dialogs
        rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Good day', now)])
        stub_rozetka_search
      when :silent then stub_request(:any, /api-seller/).to_timeout
      else stub_rozetka(rozetka_answer(how))
      end
    end
  end

  it 'calls Rozetka, or a stand-in in the end-to-end environment only' do
    with_modified_env(INCLAMO_MARKETPLACE_ROZETKA_URL: 'http://stand-in.test/rozetka', INCLAMO_E2E: nil) do
      expect(described_class.base_url).to eq('https://api-seller.rozetka.com.ua')
    end
    with_modified_env(INCLAMO_MARKETPLACE_ROZETKA_URL: 'http://stand-in.test/rozetka', INCLAMO_E2E: '1') do
      expect(described_class.base_url).to eq('http://stand-in.test/rozetka')
    end
  end

  it 'asks for the key alone: Rozetka does not say when it ends' do
    expect(described_class.credential_fields.map(&:to_h)).to eq([{ name: 'token', secret: true, required: true, kind: :text }])
  end

  # Every order has a chat, and Rozetka asks there for a review.
  it 'opens a conversation for a buyer alone' do
    expect(%i[buyer shop platform system automatic].select { |author| described_class.opens_conversation?(message(author)) }).to eq([:buyer])
  end

  it 'knows a chat by its number on the whole platform' do
    expect(described_class.thread_ids_unique?).to be(true)
  end

  it 'has a key that dies without use' do
    expect(described_class.key_dies_unused?).to be(true)
  end

  it 'names the right a role lacks for each of its lists' do
    expect(described_class.feeds(connection).map(&:right)).to eq(%i[messages messages questions_and_reviews questions_and_reviews])
    names = %w[messages questions_and_reviews].product(%w[en uk]).map do |right, locale|
      I18n.t("inclamo.marketplaces.rights.rozetka.#{right}", locale: locale)
    end
    expect(names).to eq(['Messages with buyers', 'Листування з покупцями', 'Products and reviews', 'Товари й відгуки'])
  end

  it 'looks for a verdict for a day, and for a reply nobody knows of as the others do' do
    expect(described_class.settle_after(:waiting)).to eq([15, 45, 120, 300, 900, 3600, 14_400, 43_200, 86_400])
    expect(described_class.settle_after(:unknown)).to eq(Inclamo::Marketplaces::Adapter.settle_after(:unknown))
  end

  describe '#check' do
    it 'reads the first page of both message types with the key, and what is wrong with a filter' do
      stub_rozetka_search

      check

      expect(rozetka_searches).to contain_exactly({ 'msgType' => 'orders', 'sort' => '-updated', 'page' => '1', 'expand' => 'market_title' },
                                                  { 'msgType' => 'items', 'sort' => '-updated', 'page' => '1', 'expand' => 'market_title' })
      expect(a_request(:get, RozetkaChats::ROZETKA_SEARCH)
        .with(query: hash_including({}), headers: { 'Authorization' => "Bearer #{RozetkaChats::ROZETKA_KEY}", 'Accept-Validate-Exception' => '1',
                                                    'Content-Language' => 'uk' })).to have_been_made.twice
    end

    it "takes the shop's name from a chat of either type, and no number: Rozetka names none" do
      stub_rozetka_search
      rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Good day', now)], type: RozetkaChats::SHOP)

      expect(check).to have_attributes(external_account_id: nil, name: 'Example Shop', expires_at: nil)
    end

    it 'takes the key of a shop without a chat' do
      stub_rozetka_search

      expect(check).to have_attributes(external_account_id: nil, name: nil, expires_at: nil)
    end

    it 'does not take a role that may see one message type only' do
      %w[orders items].each do |refused|
        stub_rozetka_search
        stub_request(:get, RozetkaChats::ROZETKA_SEARCH).with(query: hash_including({ 'msgType' => refused })).to_return(rozetka_failure(1010))

        expect { check }.to raise_error(errors::Forbidden) { |error| expect(error).to have_attributes(right: :messages, http_status: 200) }, refused
      end
    end

    it 'has a name for the missing right in both languages' do
      names = %i[en uk].map { |locale| I18n.t('inclamo.marketplaces.rights.rozetka.messages', locale: locale) }

      expect(names).to eq(['Messages with buyers', 'Листування з покупцями'])
    end

    it 'refuses a key no header can carry without asking Rozetka' do
      calls = stub_rozetka_search
      ["rozetka-key\nX-Other: 1", 'ключ', 'rozetka key', ''].each do |token|
        connection.credentials = { 'token' => token }

        expect { check }.to raise_error(errors::Unauthorized), "for #{token.inspect}"
      end

      expect(calls).not_to have_been_requested
    end
  end

  # A failure comes under the status 200, so its code is what counts.
  describe 'an answer that is no success' do
    def raised
      check
      nil
    rescue errors => e
      e
    end

    { Unauthorized: [1018, 1020, 5401, 6001], Forbidden: [1010], NotFound: [1019, 1021, 1404, 5404], Unavailable: [0, 1003, 1015, 1016, 5503],
      Refused: [1005, 1012, 1013, 2008, 9999] }.each do |name, codes|
      it "is #{name} for #{codes.join(', ')}" do
        codes.each do |code|
          [code, code.to_s].each do |given|
            stub_rozetka(rozetka_failure(given))

            expect(raised).to be_an_instance_of(errors.const_get(name)), "for #{given.inspect}"
          end
        end
      end
    end

    it 'goes by the status where no code is known' do
      { 401 => errors::Unauthorized, 429 => errors::Throttled, 500 => errors::Unavailable, 503 => errors::Unavailable,
        400 => errors::Refused }.each do |status, error|
        stub_rozetka(rozetka_failure(9999, status: status))

        expect(raised).to be_an_instance_of(error), "for #{status}"
      end
    end

    it 'goes by the code first: a known one says more than the status' do
      stub_rozetka(rozetka_failure(1020, status: 500))

      expect(raised).to be_an_instance_of(errors::Unauthorized)
    end

    it 'keeps the time Rozetka asks to wait' do
      stub_rozetka({ status: 429, headers: { 'Retry-After' => '30' } })

      expect(raised).to have_attributes(retry_after: 30)
    end

    # The page of whatever stands before Rozetka says nothing of the key.
    it 'is nothing we can read for a page, and for JSON that does not say it is a success' do
      stub_rozetka({ status: 403, body: '<html>Forbidden</html>' })
      expect(raised).to be_an_instance_of(errors::InvalidResponse)

      [{}, { content: { chats: [] } }, { success: 'yes', content: { chats: [] } }, { success: true }, { success: true, content: [] },
       { success: true, content: { chats: nil } }, [], '"ok"', 'null', '', '<html>Sign in</html>'].each do |answer|
        stub_rozetka({ status: 200, body: answer.is_a?(String) ? answer : answer.to_json })

        expect(raised).to be_an_instance_of(errors::InvalidResponse), "for #{answer.inspect}"
      end
    end

    it "has Rozetka's words as the reason and nowhere else, and cannot have acted" do
      stub_rozetka(rozetka_failure(1005, description: "  Перевірте правильність\nвведених даних #{'x' * 300}"))

      expect(raised.reason).to start_with('Перевірте правильність введених даних xx').and(have_attributes(length: 200))
      expect("#{raised.message} #{raised.inspect}").not_to include('Перевірте')
      expect(raised).not_to be_outcome_unknown
    end

    it 'does not fail over errors of another form' do
      [nil, [], 'refused', { code: { a: 1 }, description: [] }].each do |given|
        stub_rozetka({ status: 200, body: { success: false, errors: given }.to_json })

        expect(raised).to be_an_instance_of(errors::Refused).and(have_attributes(reason: nil)), "for #{given.inspect}"
      end
    end
  end

  it 'writes nothing of an answer or the key to the log' do
    allow(Rails).to receive(:logger).and_return(Logger.new(log = StringIO.new))
    rozetka_chats << rozetka_chat(1, [rozetka_message(5, 'Where is my lamp?', now)])
    stub_rozetka_search
    check
    rozetka.list(described_class.feeds(connection).first, cursor: nil)
    stub_rozetka(rozetka_failure(1005))
    expect { check }.to raise_error(errors::Refused)

    ['lamp', 'Buyer', 'Words of Rozetka', RozetkaChats::ROZETKA_KEY].each { |words| expect(log.string).not_to include(words) }
  end

  describe '#keep_alive' do
    it 'makes the smallest call that uses the key' do
      stub_request(:get, RozetkaChats::ROZETKA_COUNTS).to_return(rozetka_success({ total: 3, totalUnread: 1 }))

      expect(rozetka(:check).keep_alive).to be_nil
      expect(a_request(:get, RozetkaChats::ROZETKA_COUNTS).with(headers: { 'Authorization' => "Bearer #{RozetkaChats::ROZETKA_KEY}" }))
        .to have_been_made.once
    end

    it 'tells a dead key' do
      stub_rozetka(rozetka_failure(1020))

      expect { rozetka(:check).keep_alive }.to raise_error(errors::Unauthorized)
    end
  end

  describe '.rules' do
    let(:rules) { described_class.rules }

    # As the text of the AI agent is to be prepared.
    def replaced(text)
      text.gsub(Regexp.union(rules.forbidden), rules.replacements).squeeze(' ').strip
    end

    it 'lets no address, contact or file out, and all the automatic texts' do
      expect(rules).to have_attributes(text_limit: 4000, split: true, links: false, contacts: false, file_types: [], file_size: nil,
                                       automatic_texts: %i[greeting out_of_office auto_resolve])
    end

    it 'forbids the four signs Rozetka names, alone or in a longer one' do
      expect(rules.forbidden).to include('=', '+', '<', '>')
      expect(rules.forbidden.join.delete('-').chars.uniq).to match_array(%w[= + < >])
      expect(rules.replacements.keys).to eq(rules.forbidden)
      expect(rules.replacements.values.join).not_to match(/[=+<>]/)
    end

    it 'has words for each sign, so that no sentence is turned round' do
      { 'Ціна = 100 грн' => 'Ціна – 100 грн', 'Ціна=100 грн' => 'Ціна – 100 грн', '2+1' => '2 плюс 1', 'вага < 5 кг' => 'вага менше 5 кг',
        'вага > 5 кг' => 'вага більше 5 кг', 'від >= 5 кг' => 'від не менше 5 кг', '<=5 кг' => 'не більше 5 кг',
        'Кошик -> Оплата' => 'Кошик – Оплата', 'Кошик => Оплата' => 'Кошик – Оплата', 'Оплата <- Кошик' => 'Оплата – Кошик',
        'Київ <-> Львів' => 'Київ – Львів', 'Сума - 5' => 'Сума - 5' }.each do |given, expected|
        expect(replaced(given)).to eq(expected)
      end
    end
  end
end
