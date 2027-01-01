# frozen_string_literal: true

require 'rails_helper'

# The words a new hosted account's website inbox starts with, as they are in
# custom/config/website_inbox_texts.yml: an account is made with whatever the
# file holds, so what must not reach a store's visitors is caught here.
RSpec.describe Inclamo::Provisioning::WebsiteInboxTexts do
  # What the words must not speak of. A language needs its own lines before
  # words in it can be added.
  let(:not_to_name) do
    {
      'any' => { 'a number' => /\d/, 'a company' => /inclamo|chatwoot|shopify/i, 'an address' => %r{@|://|www\.}i },
      'en' => {
        'a time' => /\b(?:seconds?|minutes?|hours?|days?|weeks?|soon|shortly|quickly|instantly|immediately|at once|right away|today|tomorrow|always)\b/i,
        'voice' => /\b(?:voice|speak|spoken|calls?|calling|phones?|microphone)\b/i,
        'AI' => /\b(?:AI|artificial|bots?|chatbot|robots?|assistants?|agents?|virtual|automatic(?:ally)?)\b/i
      },
      'uk' => {
        'a time' => /секунд|хвилин|годин|\bдень\b|\bдн(?:і|ів|я)\b|тижн|скоро|незабаром|швидко|миттєво|(?:від|од)разу|негайно|сьогодні|завтра|завжди|цілодобово/i,
        'voice' => /голос|дзвін|дзвон|телефон|мікрофон/i,
        'AI' => /\bШІ\b|штучн|\bбот|чатбот|робот|асистент|агент|віртуальн|автоматичн/i
      }
    }
  end
  let(:good) do
    {
      'en' => {
        'title' => 'A heading', 'tagline' => 'A line under it.',
        'store' => [{ 'label' => 'One button', 'message' => 'The first message.' }, { 'label' => 'Another button', 'message' => 'Another message.' },
                    { 'label' => 'Last button', 'message' => 'The last message.' }],
        'no_store' => [{ 'label' => 'Only one', 'message' => 'Its message.' }]
      }
    }
  end

  def faults(texts)
    texts.flat_map { |language, words| faults_of(language, words).map { |fault| "#{language}: #{fault}" } }
  end

  def faults_of(language, words)
    return ['is no language of Chatwoot'] unless Account.locales.key?(language)
    return ['has no list of what its words must not name'] unless not_to_name.key?(language)
    return ['needs title, tagline, store and no_store'] unless words.is_a?(Hash) && words.keys.sort == %w[no_store store tagline title]

    buttons = words.values_at('store', 'no_store')
    return ['has a button without its label or message'] unless buttons.flatten.all? { |entry| entry.is_a?(Hash) && entry.keys.sort == %w[label message] }

    said = [words['title'], words['tagline'], *buttons.flatten.flat_map(&:values)]
    refused_by_the_editor(words, buttons) + named(language, said)
  end

  # The widget editor's own limits: what it would not save again is no start.
  def refused_by_the_editor(words, buttons)
    settings = Inclamo::WebsiteWidget::Settings
    checks = [-> { settings.text!(words['title'], 'Welcome heading', 120) }, -> { settings.text!(words['tagline'], 'Welcome tagline', 255) }]
    checks += buttons.map { |entries| -> { settings.validate!({ 'starters' => described_class.starters(entries) }, inbox: nil) } }
    checks.filter_map do |check|
      check.call
      nil
    rescue settings::Invalid => e
      e.message
    end
  end

  def named(language, said)
    not_to_name.values_at('any', language).reduce(:merge).filter_map do |what, pattern|
      found = said.grep(pattern)
      "names #{what} in #{found.first.inspect}" if found.any?
    end
  end

  def with_words(changes)
    { 'en' => good['en'].merge(changes) }
  end

  it 'holds only words that may be shown to any store\'s visitors, in the shape a new inbox takes' do
    expect(described_class::TEXTS).to be_a(Hash)
    expect(faults(described_class::TEXTS)).to eq([])
  end

  it 'gives them by language and by whether there is a store, and nothing for a language that has none' do
    stub_const("#{described_class}::TEXTS", good)

    expect(described_class.in_language('en', store: true)).to include(title: 'A heading', tagline: 'A line under it.')
    expect(described_class.in_language('en', store: true)[:starters].pluck('id', 'label', 'enabled'))
      .to eq([['starter-1', 'One button', true], ['starter-2', 'Another button', true], ['starter-3', 'Last button', true]])
    expect(described_class.in_language('en', store: false)[:starters])
      .to eq([{ 'id' => 'starter-1', 'label' => 'Only one', 'message' => 'Its message.', 'enabled' => true }])
    ['uk', 'pt_BR', nil].each { |language| expect(described_class.in_language(language, store: true)).to be_nil }
  end

  # The check above, on words that are wrong.
  describe 'the check of the words' do
    it 'finds nothing wrong with good ones' do
      expect(faults(good)).to eq([])
    end

    it 'finds a language that is none, one nobody can check and a missing part' do
      expect(faults('english' => good['en'])).to eq(['english: is no language of Chatwoot'])
      # YAML reads the code of Norwegian without quotes as false.
      expect(faults(false => good['en'])).to eq(['false: is no language of Chatwoot'])
      expect(faults('de' => good['en'])).to eq(['de: has no list of what its words must not name'])
      expect(faults('en' => good['en'].except('no_store'))).to eq(['en: needs title, tagline, store and no_store'])
      expect(faults(with_words('store' => [{ 'label' => 'One button' }]))).to eq(['en: has a button without its label or message'])
    end

    it 'finds what the widget editor would refuse' do
      button = { 'label' => 'A button', 'message' => 'Its message.' }

      expect(faults(with_words('title' => 'a' * 121))).to contain_exactly(/Welcome heading must be text up to 120/)
      expect(faults(with_words('title' => ' '))).to contain_exactly(/Welcome heading/)
      expect(faults(with_words('tagline' => 'a' * 256))).to contain_exactly(/Welcome tagline must be text up to 255/)
      expect(faults(with_words('store' => [button.merge('label' => 'a' * 61)]))).to contain_exactly(/Label must be text up to 60/)
      expect(faults(with_words('no_store' => [button.merge('message' => 'a' * 501)]))).to contain_exactly(/Starter message must be text up to 500/)
      expect(faults(with_words('store' => [button] * 4))).to contain_exactly(/Enable at most three starters/)
    end

    it 'finds a company, a time of reply, voice and AI, wherever they are said' do
      {
        'Welcome to Inclamo' => 'a company', 'We answer in a few minutes' => 'a time', 'We will be with you shortly' => 'a time',
        'Open 24/7' => 'a number', 'Write to help@example.test' => 'an address', 'Give us a call' => 'voice', 'Use your voice' => 'voice',
        'Ask our AI' => 'AI', 'Our assistant is here' => 'AI'
      }.each do |words, what|
        expect(faults(with_words('title' => words))).to eq(["en: names #{what} in #{words.inspect}"])
        expect(faults(with_words('no_store' => [{ 'label' => 'Only one', 'message' => words }]))).to eq(["en: names #{what} in #{words.inspect}"])
      end
      {
        'Відповімо за кілька хвилин' => 'a time', 'Ми відповімо відразу' => 'a time', 'Замовте дзвінок' => 'voice', 'Поставте питання голосом' => 'voice',
        'Вам відповість ШІ' => 'AI', 'Наш бот допоможе' => 'AI'
      }.each do |words, what|
        expect(faults('uk' => good['en'].merge('tagline' => words))).to eq(["uk: names #{what} in #{words.inspect}"])
      end
    end
  end
end
