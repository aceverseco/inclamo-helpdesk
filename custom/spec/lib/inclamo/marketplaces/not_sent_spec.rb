# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_test_adapter')

RSpec.describe Inclamo::Marketplaces::NotSent do
  include_context 'with the test marketplace'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:prom) { Inclamo::Marketplaces::Adapters::Prom }

  # The whole reason as a message carries it.
  def said(error, adapter_class = prom, locale: 'en')
    described_class.for(error, adapter_class).sentence(locale, on: adapter_class)
  end

  # Those for a reply of which a part has arrived as "rest.no_answer".
  def sentences(locale)
    all = YAML.load_file(Rails.root.join("custom/config/locales/#{locale}.yml")).dig(locale, 'inclamo', 'marketplaces', 'replies')
    all.except('rest').merge(all['rest'].transform_keys { |code| "rest.#{code}" })
  end

  # Those of single platforms.
  def own_sentences(locale)
    all = YAML.load_file(Rails.root.join("custom/config/locales/#{locale}.yml")).dig(locale, 'inclamo', 'marketplaces', 'platforms')
    all.values.flat_map { |words| words['replies'].to_h.values }
  end

  describe 'the sentences' do
    let(:english) { sentences('en') }
    let(:ukrainian) { sentences('uk') }

    def named(sentence)
      sentence.scan(/%\{(\w+)\}/).flatten.sort.uniq
    end

    it 'are the same in both languages, and name the same things' do
      expect(ukrainian.keys).to eq(english.keys)
      expect(ukrainian.transform_values { |sentence| named(sentence) }).to eq(english.transform_values { |sentence| named(sentence) })
      expect(ukrainian.select { |code, sentence| sentence == english[code] }).to be_empty
    end

    # A detail that is forgotten must not take the place of the reason.
    it 'can each be said without a single detail' do
      english.each_key do |code|
        %w[en uk fr].each do |locale|
          [false, true].each { |rest| expect(described_class.new(code.delete_prefix('rest.')).sentence(locale, rest: rest)).to match(/\A[^%{]+\z/) }
        end
      end
    end

    it 'say in another way that a part of the reply was not sent, wherever they say it of the whole' do
      deny = /not sent|Nothing (?:was|is)|could not be sent/
      denying = english.select { |code, sentence| !code.start_with?('rest.') && sentence.match?(deny) }.keys

      expect(english.keys.filter_map { |code| code[/\Arest\.(.+)/, 1] }).to include(*denying)
      expect(english.select { |code, _sentence| code.start_with?('rest.') }.values.grep(/Nothing|so the reply was not/)).to be_empty
    end

    it 'are there for every reason a reply can fail with' do
      expect(english.keys.map(&:to_sym)).to include(
        :not_connected, :no_right, :not_allowed, :file, :too_many_files, :slow_down, :refused, :not_arrived, :unknown, :answered_already, :partly,
        :blocked, :closed, :no_dialog, :empty, :not_built, :other, :files_not_taken, :text_only, :text_required, :file_without_text, :file_type,
        :file_too_large, :address_blocked, :over_budget
      )
    end

    # Whoever fails a reply for a new reason writes its sentence too.
    it 'are there for every reason named in the code' do
      code = Rails.root.glob('custom/lib/inclamo/marketplaces/{outgoing,send_service,settle,sending/*}.rb').map(&:read).join
      named = code.scan(/(?:NotSent\.new\(|refuse\(|fail!\(\w+, )(?:[^)]*\? )?:(\w+)(?: : :(\w+))?/).flatten.compact.uniq

      expect(named).to include('not_connected', 'not_allowed', 'unknown')
      expect(english.keys).to include(*named)
    end
  end

  it 'has one sentence for a code nobody has worded' do
    expect(described_class.new(:no_such_rule, platform: 'Prom.ua').sentence('en'))
      .to eq('Prom.ua does not take this reply as it is, so it was not sent. Change it and send it again.')
  end

  it 'is in English where the language has none of ours' do
    expect(described_class.new(:closed, platform: 'Prom.ua').sentence('fr')).to eq('The dialog is closed on Prom.ua.')
    expect(described_class.new(:closed, platform: 'Prom.ua').sentence('uk')).to eq('Діалог на Prom.ua закрито.')
  end

  it 'says how much was sent after the reason of the part that failed' do
    refused = described_class.for(errors::Refused.new('prom refused', reason: 'Чат вимкнено'), prom)
    closed = described_class.for(errors::ThreadClosed.new, prom)

    expect(described_class.new(:partly, sent: 1, total: 2, because: refused).sentence('en'))
      .to eq('Prom.ua refused the reply: Чат вимкнено. 1 of 2 parts were sent. Sending again sends the rest.')
    expect(described_class.new(:partly, sent: 1, total: 3, because: closed).sentence('uk'))
      .to eq('Діалог на Prom.ua закрито. Надіслано 1 з 3 частин. Повторне надсилання надішле решту.')
  end

  it 'does not say that nothing was sent where a part was, nor that sending again helps where it does not' do
    said = lambda do |error, locale|
      described_class.new(:partly, sent: 1, total: 2, because: described_class.for(error, prom)).sentence(locale)
    end

    expect(said.call(errors::Refused.new(reason: :file_missing), 'en'))
      .to eq('A file of this reply could not be read. 1 of 2 parts were sent. Send the rest as a new reply.')
    expect(said.call(errors::Refused.new(reason: :file_missing), 'uk'))
      .to eq('Файл цієї відповіді не вдалося прочитати. Надіслано 1 з 2 частин. Решту надішліть новою відповіддю.')
    expect(said.call(errors::Throttled.new(retry_after: 600), 'fr'))
      .to eq('Prom.ua asks us to slow down. Wait 10 min. 1 of 2 parts were sent. Sending again sends the rest.')
  end

  it 'names what kept a reply from being looked for, and does not say of it that it was not sent' do
    said = lambda do |code, locale, **details|
      described_class.new(:unknown, platform: 'Prom.ua', because: described_class.new(code, platform: 'Prom.ua', **details)).sentence(locale)
    end
    open = 'We could not check whether Prom.ua took the reply. Look there before sending again.'

    expect(said.call(:closed, 'en')).to eq("The dialog is closed on Prom.ua. #{open}")
    expect(said.call(:not_allowed, 'en', fragment: 'x')).to eq("Prom.ua does not allow \"x\". #{open}")
    expect(said.call(:too_long, 'en', limit: 9)).to eq("Prom.ua takes only one message of up to 9 characters. #{open}")
    expect(said.call(:slow_down, 'uk')).to start_with('Prom.ua просить сповільнитися. Зачекайте хвилину. Не вдалося перевірити')
    %i[unsupported automatic_text not_built].each do |code|
      expect("#{said.call(code, 'en')} #{said.call(code, 'uk')}").not_to match(/not sent|не надіслано/)
    end
  end

  it 'has what somebody wrote in the sentence only, never in its message' do
    failure = described_class.new(:not_allowed, platform: 'Prom.ua', fragment: '+15005550123')

    expect(failure.sentence('en')).to eq('Prom.ua does not allow "+15005550123". Change the text and send it again.')
    expect("#{failure.message} #{failure.inspect} #{failure.full_message}").not_to include('5005550123')
  end

  it 'names a blocked reply by the words of the platform, by ours, or without any' do
    blocked = ->(**reason) { described_class.new(:blocked, platform: 'Prom.ua', **reason).sentence('en') }

    expect(blocked.call(reason: 'Реклама.')).to eq('Prom.ua blocked this reply: Реклама. Write a new text.')
    expect(blocked.call(reason: :text_only)).to eq('Prom.ua takes only text here. Nothing was sent. Send the text without a file.')
    expect(blocked.call(reason: :not_worded_yet)).to eq('Prom.ua blocked this reply. Write a new text.')
    expect(blocked.call).to eq('Prom.ua blocked this reply. Write a new text.')
  end

  # Where the common sentence does not fit a platform.
  describe "a platform's own sentences" do
    let(:monomarket) { Inclamo::Marketplaces::Adapters::Monomarket }
    let(:own) do
      %w[en uk].index_with do |locale|
        YAML.load_file(Rails.root.join("custom/config/locales/#{locale}.yml")).dig(locale, 'inclamo', 'marketplaces', 'platforms')
      end
    end

    def said(code, locale, on: monomarket, **)
      described_class.new(code, platform: on.title).sentence(locale, on: on, **)
    end

    it 'stand in place of the common ones, and the others name it as the language does' do
      expect(said(:closed, 'en')).to start_with('This request is closed. It can be reopened only in the monomarket cabinet')
      expect(said(:closed, 'uk')).to start_with('Звернення закрите.')
      expect(said(:closed, 'fr')).to eq(said(:closed, 'en'))
      expect(said(:closed, 'uk', on: prom)).to eq('Діалог на Prom.ua закрито.')
      expect(said(:refused_silently, 'uk')).to eq('monoмаркет не приймає цю відповідь і не пояснює чому.')
      expect(described_class.new(:not_arrived, platform: 'A site of it').sentence('en', on: monomarket)).to include('on A site of it')
    end

    it 'are said of a part too, but not that nothing was sent where the common ones know better' do
      expect(said(:closed, 'en', rest: true)).to eq(said(:closed, 'en'))
      expect(said(:text_required, 'en')).to eq('monomarket needs a text beside a file. Nothing was sent.')
      expect(said(:text_required, 'en', rest: true)).to eq('monomarket takes a file only together with a text.')
      partly = described_class.new(:partly, sent: 1, total: 2, because: described_class.for(errors::ThreadClosed.new, monomarket))
      expect(partly.sentence('uk', on: monomarket)).to match(/\AЗвернення закрите\..* Надіслано 1 з 2 частин\./)
    end

    it 'are the same in both languages, for codes that have a common sentence' do
      keys = own.transform_values { |all| all.transform_values { |words| [words.keys, words['replies']&.keys] } }

      expect(keys['uk']).to eq(keys['en'])
      expect(own['en'].values.flat_map { |words| words['replies'].to_h.keys } - sentences('en').keys).to be_empty
    end
  end

  describe '.for' do
    it 'names a missing right as the cabinet does, and does without where nobody knows which' do
      expect(said(errors::Forbidden.new('no', right: :chat)))
        .to eq('The key may not send messages. Open "Chat: read and write" in the Prom.ua cabinet.')
      expect(said(errors::Forbidden.new('no', right: :chat), locale: 'uk'))
        .to eq('Ключ не дозволяє надсилати повідомлення. Відкрийте «Чат: читання та запис» у кабінеті Prom.ua.')
      expect(said(errors::Forbidden.new('no'))).to start_with('Prom.ua does not let this shop send messages.')
      expect(said(errors::Forbidden.new('no', right: :other), test_market)).to start_with('Test Market does not let this shop send messages.')
      expect(said(errors::Forbidden.new('no', problem: :application_refused))).to start_with("Prom.ua does not accept this helpdesk's application")
    end

    it 'says how long to wait where a minute is not enough' do
      [errors::Throttled.new, errors::Throttled.new(retry_after: 60)].each do |error|
        expect(said(error)).to eq('Prom.ua asks us to slow down, so the reply was not sent. Send it again in a minute.')
      end
      expect(said(errors::Throttled.new(retry_after: 1790))).to end_with('Send it again in 30 min.')
    end

    it 'does not say of a platform we did not ask that it wants less of us' do
      [errors::OverBudget.new(retry_after: 40), errors::MethodOverBudget.new(retry_after: 40)].each do |error|
        expect(said(error))
          .to eq('The helpdesk has used up the requests Prom.ua takes in a minute, so the reply was not sent. Send it again in a minute.')
      end
    end

    # A minute that has begun has not passed yet.
    it 'says until when the platform takes no requests from our address, by the clock it is given' do
      travel_to(Time.utc(2026, 12, 28, 10, 0, 20))
      blocked = described_class.for(errors::EgressBlocked.new(retry_after: 1800), prom)

      expect(blocked.sentence('en'))
        .to eq('Prom.ua takes no requests from this server until 10:31 UTC. The reply was not sent. Send it again after that.')
      expect(blocked.sentence('uk', zone: ActiveSupport::TimeZone['Europe/Kyiv']))
        .to eq('До 12:31 Prom.ua не приймає запити з цього сервера. Відповідь не надіслано. Надішліть її ще раз після цього часу.')
      expect(described_class.new(:partly, sent: 1, total: 2, because: blocked).sentence('en', zone: ActiveSupport::TimeZone['Europe/Kyiv']))
        .to eq('Prom.ua takes no requests from this server until 12:31. 1 of 2 parts were sent. Sending again sends the rest.')
      expect(said(errors::EgressBlocked.new)).to eq('Prom.ua asks us to slow down, so the reply was not sent. Send it again in a minute.')
    end

    it "shows the platform's own words cut to a sensible length, and says so when it gave none" do
      expect(said(errors::Refused.new('prom refused', reason: "Чат  вимкнено\n"))).to eq('Prom.ua refused the reply: Чат вимкнено')
      expect(said(errors::Refused.new('prom refused', reason: 'x' * 900)).length).to be < 340
      expect(said(errors::Refused.new('prom refused'))).to eq('Prom.ua refused the reply and did not say why.')
    end

    it "turns a rule only the platform's adapter knows into a sentence with the platform's limits" do
      expect(said(errors::Refused.new(reason: :text_required))).to start_with('Prom.ua takes a file only together with a text.')
      expect(said(errors::Refused.new(reason: :file_type))).to eq('Prom.ua takes only JPG, PNG, PDF up to 10 MB. Nothing was sent.')
      expect(said(errors::Refused.new(reason: :too_many_files), Inclamo::Marketplaces::Adapters::Olx)).to include('9 at most')
      expect(said(errors::Refused.new(reason: :too_many_files))).to start_with('Prom.ua does not take this reply as it is')
      expect(said(errors::Refused.new(reason: :never_heard_of))).to start_with('Prom.ua does not take this reply as it is')
      expect(said(errors::Refused.new(reason: :order_not_found))).to eq('This order is not found on Prom.ua, so the reply was not sent.')
    end

    it 'tells apart what never left, what nobody knows, and a dialog that is closed or not there' do
      expect(said(errors::Unauthorized.new)).to start_with('The shop is not connected')
      expect(said(errors::Unreachable.new)).to start_with('Prom.ua does not answer, so the reply was not sent.')
      [errors::Timeout, errors::Unavailable, errors::InvalidResponse].each do |error|
        expect(said(error.new)).to start_with('We could not check whether Prom.ua took the reply.')
      end
      expect(said(errors::ThreadClosed.new)).to eq('The dialog is closed on Prom.ua.')
      expect(said(errors::NotFound.new)).to start_with('This dialog is not found on Prom.ua')
      expect(said(ArgumentError.new('a word of a buyer'))).to eq('The reply could not be sent to Prom.ua. Send it again in a minute.')
    end

    # Inside a sentence its name would need an ending.
    it "begins a sentence with the platform's name as the language writes it" do
      epicentr = Inclamo::Marketplaces::Adapters::Epicentr
      refused = errors::Refused.new(reason: 'Not %{platform} yet')

      expect(said(refused, epicentr, locale: 'uk')).to eq('Епіцентр не приймає цю відповідь: Not %{platform} yet')
      expect(said(refused, epicentr)).to eq('Epicentr refused the reply: Not %{platform} yet')
      expect(said(errors::NotFound.new, epicentr, locale: 'uk')).to start_with('Цей діалог не знайдено на Epicentr,')
      expect(said(refused, locale: 'uk')).to start_with('Prom.ua не приймає')
    end

    it 'does not put the name again further on, where it would need an ending' do
      ours = %w[en uk].flat_map { |locale| sentences(locale).values + own_sentences(locale) }
      expect(ours.select { |sentence| sentence.start_with?('%{platform}') && sentence.scan('%{platform}').many? }).to be_empty

      expect(said(errors::Forbidden.new('no'), Inclamo::Marketplaces::Adapters::Epicentr, locale: 'uk'))
        .to eq('Епіцентр не дозволяє цьому магазину надсилати повідомлення. Перевірте в кабінеті продавця, що дозволено.')
    end

    # In the past tense it would have to be of one gender: "Rozetka відхилила", "Епіцентр відхилив".
    it 'says in Ukrainian nothing of a platform that would give it a gender' do
      platforms = Inclamo::Marketplaces::ADAPTERS.keys.map { |key| Inclamo::Marketplaces.adapter_class(key) }
      names = platforms.flat_map { |platform| [platform.title, platform.title_in('uk')] }.uniq
      past = /(?:#{Regexp.union(names)})(?: не)? \p{L}+(?:в|вся|ла|лася)(?!\p{L})/

      told = platforms.flat_map do |platform|
        sentences('uk').keys.flat_map do |code|
          details = { platform: platform.title, reason: 'x', right: 'x', minutes: 5, limit: 5, name: 'x', types: ['x'], ends_at: Time.current }
          [false, true].map { |rest| described_class.new(code.delete_prefix('rest.'), **details).sentence('uk', on: platform, rest: rest) }
        end
      end
      expect(told.uniq.grep(past)).to be_empty
    end

    it 'leaves one of its own as it is' do
      failure = described_class.new(:empty)

      expect(described_class.for(failure, prom)).to equal(failure)
    end
  end
end
