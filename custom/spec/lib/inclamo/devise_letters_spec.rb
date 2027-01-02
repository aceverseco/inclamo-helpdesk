# frozen_string_literal: true

require 'rails_helper'

# Chatwoot's letters for a new password and a new e-mail address in the language
# of whoever reads them (Inclamo::DeviseLetters, capability interface-language).
RSpec.describe Inclamo::DeviseLetters do
  let(:account) { create(:account, locale: 'en') }
  let(:user) { create(:user, account: account, name: 'Kim', email: 'kim@example.test') }

  def in_language(profile, of_account: 'en')
    account.update!(locale: of_account)
    user.update!(ui_settings: profile ? { 'locale' => profile } : {})
  end

  # What a person reads: the subject and the words, without the styles.
  def read(mail)
    page = Nokogiri::HTML(mail.body.decoded.force_encoding('UTF-8'))
    page.css('style').remove
    [mail.subject, page.text.squish]
  end

  def link(mail)
    URI.parse(Nokogiri::HTML(mail.body.decoded).css('a').pluck('href').find { |address| address.include?('token=') })
  end

  def password_letter(**params)
    Devise::Mailer.with(account: nil, **params).reset_password_instructions(user, 'password-token')
  end

  def address_letter(to: 'new@example.test', **params)
    user.unconfirmed_email = to
    Devise::Mailer.with(account: nil, **params).confirmation_instructions(user, 'address-token', to: to)
  end

  def hosted(&)
    with_modified_env(INCLAMO_APP_PROVISIONING_SECRET: 'x' * 32, &)
  end

  it 'asks for a new password in Ukrainian, with the link Chatwoot\'s letter has' do
    asked = { redirect_url: 'https://helpdesk.example.test/start', sso_account_id: '7' }
    in_language(nil)
    chatwoots = link(password_letter(**asked))
    in_language('uk')
    letter = password_letter(**asked)

    expect(read(letter)).to eq(['Зміна пароля в Inclamo Helpdesk',
                                'Ми отримали запит на зміну пароля для цієї пошти. Щоб задати новий, відкрийте посилання нижче. ' \
                                'Задати новий пароль Якщо це були не ви, просто проігноруйте лист: пароль не зміниться.'])
    expect(link(letter)).to eq(chatwoots)
    expect(chatwoots.query).to include('reset_password_token=password-token', 'route_url=', 'sso_account_id=7')
  end

  it 'confirms a new address in Ukrainian, with the link Chatwoot\'s letter has' do
    in_language(nil)
    chatwoots = link(address_letter)
    in_language('uk')
    letter = address_letter

    expect(read(letter)).to eq(['Підтвердьте адресу пошти в Inclamo Helpdesk',
                                'Вітаємо, Kim! Ми отримали запит змінити адресу пошти в Inclamo Helpdesk на new@example.test. ' \
                                'Щоб підтвердити нову адресу, відкрийте посилання нижче. Підтвердити адресу пошти ' \
                                'Якщо це були не ви, просто проігноруйте лист: нічого не зміниться.'])
    expect([letter.to, link(letter)]).to eq([['new@example.test'], chatwoots])
  end

  it 'names on a hosted installation the browser the link needs, and the new address in place of the person' do
    in_language('uk')

    hosted do
      expect(read(address_letter).last).to start_with('Вітаємо, new@example.test! Ми отримали запит')
        .and include('відкрийте посилання нижче в браузері, де ви ввійшли в хелпдеск.')
    end
  end

  it 'goes by the language of the profile, and without one by the account\'s' do
    languages = { [nil, 'uk'] => true, %w[uk en] => true, %w[en uk] => false, [nil, 'en'] => false, %w[pl uk] => false }
    languages.each do |(profile, of_account), ukrainian|
      in_language(profile, of_account: of_account)

      said = [password_letter, address_letter].map { |letter| read(letter).last }
      expect(said.map { |words| words.match?(/Ми отримали запит/) }).to eq([ukrainian, ukrainian]), "#{profile} #{of_account}"
      expect(said.map { |words| words.match?(/Someone has requested|Confirm your new email address/) }).to eq([!ukrainian, !ukrainian])
    end
  end

  it 'leaves the language of the work after it, and the next letter, as they were' do
    in_language('uk')
    password_letter.subject
    other = create(:user, account: create(:account, locale: 'en'))

    expect(I18n.locale).to eq(:en)
    expect(read(Devise::Mailer.with(account: nil).reset_password_instructions(other, 'token')).last).to include('Someone has requested')
  end

  # Chatwoot makes a letter in the language of the account it is asked for in, and
  # takes the subject from there, also of the letters it has in English alone.
  it 'leaves the first confirmation of an address to Chatwoot, with the subject that has' do
    in_language('uk', of_account: 'uk')

    subject, words = read(Devise::Mailer.with(account: account).confirmation_instructions(user, 'token'))

    expect(subject).to eq('Інструкції з підтвердження')
    expect(words).to include('Hi Kim,')
  end

  it 'leaves the subjects to Chatwoot for a person who reads its letters in an account whose language is Ukrainian' do
    in_language('en', of_account: 'uk')

    expect([password_letter(account: account), address_letter(account: account)].map(&:subject))
      .to eq(['Інструкції по скиданню пароля', 'Інструкції з підтвердження'])
  end
end
