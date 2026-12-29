# frozen_string_literal: true

require 'rails_helper'

# Every number is made up, also those written as Ukrainian ones.
RSpec.describe Inclamo::Marketplaces::Text do
  # A platform that allows nothing but words.
  let(:strict) { rules }
  let(:open_rules) { rules(links: true, contacts: true) }
  let(:signs) do
    { '->' => ' – ', '>=' => ' не менше ', '=' => ' – ', '+' => ' плюс ', '<' => ' менше ', '>' => ' більше ' }
  end

  def rules(**given)
    Inclamo::Marketplaces::Rules.new(text_limit: 2000, split: true, links: false, contacts: false, forbidden: [], replacements: {}, file_types: [],
                                     file_size: 0, files_per_reply: nil, automatic_texts: [], **given)
  end

  describe '.fragment' do
    [
      '0671234567', '067 123 45 67', '067-123-45-67', '(067) 123-45-67', '380671234567', '+380671234567', '+38 (067) 123-45-67',
      '38 067 123 45 67', '8 067 123 45 67', '067.123.45.67', '067 1234567', '067 12 34 567', '067–123–45–67', "067\u00A0123\u00A045\u00A067",
      '044 123 45 67', '0 800 123 456', '0800123456', '+15005550123', '380 67 123 45 67', '380-67-123-45-67', '380 (67) 123-45-67',
      '00380671234567', '+380 (67) 123 45 67', '+38 067 - 123 - 45 - 67', '067 - 123 - 45 - 67', '067/123/45/67', '067_123_45_67',
      "067\u2212123\u221245\u221267", '0 800 30 20 10', '0-800-30-20-10', '(0312) 61-23-45', '0312 61-23-45', '(03122) 2-34-56', '(500) 555-0123',
      '0(67)1234567', '0 (67) 123-45-67', '0 67 123 45 67', '0-67-123-45-67', '0(44)123-45-67', '0562-12-34-56', '067 1 234 567',
      '0671 234 567', '0562 123456', '0048 501 234 567', '+48 501 234 567'
    ].each do |number|
      it "finds the number #{number} where contacts are not allowed, as it is written" do
        text = "Телефонуйте #{number}, чекаємо"

        expect(described_class.fragment(text, strict)).to eq(number)
        expect(described_class.fragment(text, rules(links: true))).to eq(number)
        expect(described_class.fragment(text, rules(contacts: true))).to be_nil
      end
    end

    it 'finds a number written onto the name of a messenger, and one of several in a row' do
      expect(described_class.fragment('Viber0671234567', strict)).to eq('0671234567')
      expect(described_class.fragment('тел0671234567', strict)).to eq('0671234567')
      expect(described_class.fragment('067 123 45 67 050 123 45 67, з 10:00', strict)).to eq('067 123 45 67')
      expect(described_class.fragment('Замовлення 12345 067 123 45 67 100 грн', strict)).to eq('067 123 45 67')
    end

    %w[магазин.укр мій-магазин.укр/каталог магазин.com.ua крамниця.com https://магазин.укр/x www.example.com example.com.ua t.me/example
       xn--80aaxgrpt.xn--j1amh 192.0.2.7 192.0.2.7:8080/shop https://example.com/manual-2.pdf example-shop.com/manual-2.pdf].each do |address|
      it "finds the address #{address} where links are not allowed, as it is written" do
        text = "Заходьте на #{address}, чекаємо"

        expect(described_class.fragment(text, strict)).to eq(address)
        expect(described_class.fragment(text, rules(contacts: true))).to eq(address)
        expect(described_class.fragment(text, rules(links: true))).to be_nil
      end
    end

    [
      'посилка 20450123456789', 'посилка 59001234567890', 'посилка 20 4501 2345 6789', 'посилка 2045 0671 2345 67', 'замовлення №345678901',
      'замовлення 050123456', 'штрихкод 4820671234567', '28.12.2026 10:00', '01.02.2026', 'за 02.2026 1200 грн', '1 299,00 грн', '12 500 грн',
      '1 000 000 шт', 'від 050 до 100 см', '100x200x300', '10:00-19:00', '03150, м.Київ, вул.Хрещатик,1', 'і т.д. і т.п.',
      'ТТН 59 0012 3456 7890', 'ТТН 59 0672 3456 7890', 'IBAN UA21 3223 1300 0002 6007 2335 66001', 'IBAN UA213223130000026007233566001',
      'артикул 030 115 561 AN', 'артикул 036-109-119', 'артикул AB0671234567', 'розміри 080 086 092 098', 'розміри 092 098 104 110',
      'manual-2.pdf', 'photo_1.JPG', 'price-2026.v2.xlsx', 'версія 1.2.3',
      'розміри: 38 + 39 40 41 42 43', 'розміри 38 +39 40 41 42 43', 'суму 1 200 000 + 1 000 000 грн', 'зарплата +10 000-15 000', '+1 250 000 грн',
      'розміри 0 50 56 62 68 74 80', 'позначки 0 55 100 20 30 40', 'ціни 0 50 100 150 200'
    ].each do |words|
      it "lets #{words} stay" do
        expect(described_class.fragment("Ось #{words}, дякуємо", strict)).to be_nil
      end
    end

    it 'leaves sizes and sums as they are in what an AI agent wrote' do
      ['Є розміри: 38 + 39 40 41 42 43', 'Разом 1 200 000 + 1 000 000 грн'].each { |text| expect(described_class.plain(text, strict)).to eq(text) }
    end

    it 'does not take a missing space after a full stop for an address' do
      ['Дякую.Укр поштою надішлемо', 'Дякую.укрпоштою надішлемо', 'Дякую.укр.поштою', 'Дякую.Є ще'].each do |text|
        expect(described_class.fragment(text, strict)).to be_nil
      end
    end

    it 'takes an email for a contact, not for the domain in it' do
      expect(described_class.fragment('Пишіть на info.shop@example.com', rules(contacts: true))).to be_nil
      expect(described_class.fragment('Пишіть на info.shop@example.com', rules(links: true))).to eq('info.shop@example.com')
    end

    it 'finds the first of what is not allowed, a sign or an address' do
      with_signs = rules(forbidden: signs.keys, replacements: signs)

      expect(described_class.fragment('Розмір >= 5, example.com', with_signs)).to eq('>=')
      expect(described_class.fragment('На example.com розмір > 5', with_signs)).to eq('example.com')
      expect(described_class.fragment('Розмір 5', with_signs)).to be_nil
    end

    it 'shows a long one cut short' do
      expect(described_class.fragment("https://example.com/#{'a' * 200}", strict)).to eq("https://example.com/#{'a' * 40}…")
    end

    # A pattern without an end to its parts would take minutes.
    it 'is quick with the longest text a message can have' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      ['a.', 'a-', 'а.', '1.', 'a@', '067 ', '0 (', '0 ', '+39 40 ', '| - ', '_а *', '&#'].each do |piece|
        described_class.plain(piece * (150_000 / piece.size), strict)
      end

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 15
    end
  end

  describe '.plain' do
    it 'takes markdown and tags out and keeps the words' do
      text = "## Ваше замовлення\n\n**Відправлено** у *понеділок*, номер `20450123456789`.\n\n* перше\n* друге\n\nМожна <b>забрати</b>.<br>Чекаємо"

      expect(described_class.plain(text, open_rules))
        .to eq("Ваше замовлення\n\nВідправлено у понеділок, номер 20450123456789.\n\n- перше\n- друге\n\nМожна забрати.\nЧекаємо")
    end

    it 'leaves the signs of an address, a face and a line to write on' do
      text = 'Ось https://example.com/_new_/a_b та example.com/_x_/y~~z~~, ПІБ: ____________, ^_^ дякую ^_^, >_<'

      expect(described_class.plain(text, open_rules)).to eq(text)
      expect(described_class.plain('**[Каталог](https://example.com/_new_/a_b)** і *https://example.com/a*b*', open_rules))
        .to eq('Каталог (https://example.com/_new_/a_b) і https://example.com/a*b')
      expect(described_class.plain("* ^_^ раз\n* ^_^ два\n\n***\n\n__Так__ і _ні_", open_rules)).to eq("- ^_^ раз\n- ^_^ два\n\nТак і ні")
    end

    it 'writes a table as lines, and an entity as its sign' do
      table = "Розміри:\n\n| **Розмір** | Ціна |\n|:---|---:|\n| 42 | 100 грн |\n| 43 | |\n\nA | B"

      expect(described_class.plain(table, open_rules)).to eq("Розміри:\n\nРозмір – Ціна\n42 – 100 грн\n43\n\nA | B")
      expect(described_class.plain('M&amp;S&nbsp;42 &laquo;Літо&raquo; &#8211; 5&#x20;шт, R&D; &#0; &#xD800; &lt;b&gt;', open_rules))
        .to eq('M&S 42 «Літо» – 5 шт, R&D; &#0; &#xD800; <b>')
      expect(described_class.plain('Ширина &lt; 5', rules(forbidden: ['<'], replacements: { '<' => ' менше ' }))).to eq('Ширина менше 5')
    end

    it 'leaves marks inside a word, and signs written with a backslash' do
      expect(described_class.plain('Розмір ширина*висота*глибина, файл мій_файл_новий', open_rules))
        .to eq('Розмір ширина*висота*глибина, файл мій_файл_новий')
      expect(described_class.plain('1\. Перше \*зірка\*', open_rules)).to eq('1. Перше *зірка*')
    end

    it 'says where a link leads where links are allowed, and keeps its words alone where they are not' do
      text = 'Ось [відстеження](https://example.com/a_b_c "Посилка"), <https://example.com/d>, [пошта](mailto:shop@example.com)'

      expect(described_class.plain(text, open_rules))
        .to eq('Ось відстеження (https://example.com/a_b_c), https://example.com/d, пошта (shop@example.com)')
      expect(described_class.plain(text, rules(links: true))).to eq('Ось відстеження (https://example.com/a_b_c), https://example.com/d, пошта')
      expect(described_class.plain(text, strict)).to eq('Ось відстеження,, пошта')
      expect(described_class.plain('[example.com](https://example.com) і <a href="https://example.com/x">сторінка</a>', open_rules))
        .to eq('example.com (https://example.com) і сторінка (https://example.com/x)')
    end

    it 'takes out numbers and addresses that are not allowed, and nothing where all are' do
      text = 'Телефон (067) 123-45-67 або магазин.укр. Посилка 20450123456789, 1 299 грн :)'

      expect(described_class.plain(text, strict)).to eq('Телефон або. Посилка 20450123456789, 1 299 грн:)')
      expect(described_class.plain(text, open_rules)).to eq(text)
    end

    it 'puts words in place of forbidden signs, after the tags and addresses, each sign once' do
      with_signs = rules(forbidden: signs.keys, replacements: signs)

      expect(described_class.plain('<b>А</b> -> Б, 2+2 >= 3, a < b, https://example.com/?a=1', with_signs))
        .to eq('А – Б, 2 плюс 2 не менше 3, a менше b,')
      expect(described_class.plain('5 = 5', rules(forbidden: ['=']))).to eq('5 5')
    end

    it 'takes out what the replacing brings together' do
      expect(described_class.plain('На example|.com', rules(forbidden: ['|']))).to eq('На')
    end

    it 'is empty when nothing else was in the text' do
      expect(described_class.plain('https://example.com 0671234567', strict)).to eq('')
      expect(described_class.plain(nil, strict)).to eq('')
    end
  end

  # Each text as the composer of the dashboard stores it: bold and italic with
  # stars, a line break with a backslash, and what was typed as it was typed.
  describe '.as_written' do
    it 'takes out what the composer adds to the words of a person' do
      composed = "Добрий день!\n\nТак, **є** *одна*, ***остання***.\\\n\\\nРазом\\\n\\---\\\n**[тут](https://example.com/a*b)** і \\![фото]\n"

      expect(described_class.as_written(composed))
        .to eq("Добрий день!\n\nТак, є одна, остання.\n\nРазом\n---\n[тут](https://example.com/a*b) і ![фото]")
      expect(described_class.as_written('**Жирний *та похилий***, *слово **ще** слово*, а**б**в')).to eq('Жирний та похилий, слово ще слово, абв')
      expect(described_class.as_written('(**«Літо»**), **https://example.com/a_b**, *https://example.com/*')).to eq(
        '(«Літо»), https://example.com/a_b, https://example.com/'
      )
    end

    # An AI agent, and a person who marks a word up to its colon, set no blank
    # where Markdown wants one.
    {
      '**Ціна:**1200 грн' => 'Ціна:1200 грн', '**Розміри:**S, M, L' => 'Розміри:S, M, L', '**Доставка:**безкоштовно' => 'Доставка:безкоштовно',
      '100*грн*' => '100грн', '**"Літо"**є' => '"Літо"є', 'Доставка**(безкоштовна)**' => 'Доставка(безкоштовна)', '**-20%**на все' => '-20%на все',
      '**Крок 2.**Оплатіть' => 'Крок 2.Оплатіть', '*Доставка:*2 дні' => 'Доставка:2 дні', '***Увага!***Тільки сьогодні' => 'Увага!Тільки сьогодні',
      '**Ціна:**1200 та **колір:**синій' => 'Ціна:1200 та колір:синій'
    }.each do |marked, words|
      it "takes the marks out of #{marked}, a person's and an AI agent's" do
        expect(described_class.as_written(marked)).to eq(words)
        expect(described_class.plain(marked, open_rules)).to eq(words)
      end
    end

    it "takes the underscores of an AI agent's italics out also before a word" do
      expect(described_class.plain('_Доставка:_2 дні', open_rules)).to eq('Доставка:2 дні')
    end

    [
      'Файли *.jpg/*.png', 'Файли *.jpg, *.png та *.*', '(*_*)', 'x**2 + y**2', '10*15*20', 'Ш*В*Г', '100**, або 200**', 'набери *100#'
    ].each do |typed|
      it "leaves the signs somebody typed in #{typed}" do
        expect(described_class.as_written(typed)).to eq(typed)
        expect(described_class.plain(typed, open_rules)).to eq(typed)
      end
    end

    it 'takes a backslash for a line break only before the next line of a paragraph' do
      expect(described_class.as_written("C:\\temp\\\n\nдалі")).to eq("C:\\temp\\\n\nдалі")
      expect(described_class.as_written('C:\\temp\\')).to eq('C:\\temp\\')
      expect(described_class.as_written("перший\\\nдругий")).to eq("перший\nдругий")
    end

    [
      'https://youtu.be/_OBlgSz8sSM та https://youtu.be/_x7Rk2pLw0A', 'https://example.com/_catalog_/a', 'https://example.com/*a*/b, *',
      'www.example.com/*a*/b', 'example.com/*a*/b', 'ПІБ: ____________', 'ПІБ: ____ ____', '__init__ і _x_', '*** АКЦІЯ ***', '**** АКЦІЯ ****',
      '****АКЦІЯ****', '^_^ дякую ^_^', '^*^ дякую ^*^', 'Ціна (*) та (*) за умови', 'Ціна "*" та "*" за умови', 'Ціна 100* та 200*',
      '* перше, * друге', '*) поки є, *) до 1.02', 'ширина*висота*глибина', '5 * 3 * 2', '2*3 та 4*5', 'мій_файл_новий', '- знижка', '1. перше',
      '~~старе~~ `код`', '# 5', 'C:\\Users\\!new', '\\*не похилий\\*', '¯\\_(ツ)_/¯', '[тут](https://example.com)', '| Розмір | Ціна |',
      'M&amp;S', '<b>жирний</b>'
    ].each do |words|
      it "leaves #{words} as it is" do
        expect(described_class.as_written(words)).to eq(words)
      end
    end

    it 'takes no mark from one paragraph into the next' do
      expect(described_class.as_written("*перше\n\nдруге*")).to eq("*перше\n\nдруге*")
      expect(described_class.as_written("*перше\nдруге*")).to eq("перше\nдруге")
    end

    it 'is quick with the longest text a message can have' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      ['*а ', 'а* ', '**а*', '*(', 'а.', '*а **б '].each { |piece| described_class.as_written(piece * (150_000 / piece.size)) }

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 15
    end
  end

  describe '.split' do
    let(:sentence) { 'Посилка вже їде до вас, її привезуть за кілька днів. ' }

    it 'leaves a text within the limit whole' do
      expect(described_class.split(sentence, 100)).to eq([sentence.strip])
    end

    it 'cuts a reply of 3,000 characters in two, between sentences' do
      parts = described_class.split(sentence * 57, 2000)

      expect(parts.size).to eq(2)
      expect(parts.map(&:length)).to all(be <= 2000)
      expect(parts).to all(end_with('днів.').and(start_with('Посилка')))
      expect(parts.join(' ')).to eq((sentence * 57).strip)
    end

    it 'keeps a sentence of the whole limit whole, whatever follows it' do
      first = "#{'а' * 99}."

      expect(described_class.split("#{first} Далі.", 100)).to eq([first, 'Далі.'])
    end

    it 'cuts a sentence longer than a message between words, and a word longer than a message inside it' do
      expect(described_class.split("#{'слово ' * 40}кінець", 100).map(&:length)).to all(be <= 100)
      expect(described_class.split("#{'слово ' * 40}кінець", 100).join(' ')).to eq("#{'слово ' * 40}кінець")
      expect(described_class.split('x' * 250, 100).map(&:length)).to eq([100, 100, 50])
    end

    it 'counts an emoji as the most a platform may count it' do
      parts = described_class.split('😀' * 120, 100)

      expect(parts.map(&:length)).to eq([50, 50, 20])
      expect(parts.map { |part| described_class.length(part) }).to eq([100, 100, 40])
    end

    it 'never cuts inside a sign made of several characters' do
      family = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}"
      [family, "\u{1F1FA}\u{1F1E6}", "\u{1F44D}\u{1F3FD}", "и\u0306", "1\uFE0F\u20E3"].each do |sign|
        parts = described_class.split("#{sign * 90}!", 101)

        expect(parts.size).to be > 1
        expect(parts.map { |part| described_class.length(part) }).to all(be <= 101)
        expect(parts.join.delete('!').scan(sign).size).to eq(90)
        expect(parts.flat_map { |part| part.delete('!').grapheme_clusters }.uniq).to eq([sign])
      end
    end

    it 'keeps the limit even where one sign alone is longer' do
      expect(described_class.split("a#{"\u0301" * 250}", 100).map(&:length)).to eq([100, 100, 51])
    end

    it 'gives no empty part' do
      expect(described_class.split("\n \n\u00A0", 100)).to eq([])
      expect(described_class.split("#{'а' * 99}.\n\n\n\n#{'б' * 99}.", 100)).to eq(["#{'а' * 99}.", "#{'б' * 99}."])
    end
  end
end
