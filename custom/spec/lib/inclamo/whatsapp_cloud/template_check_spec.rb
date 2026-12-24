# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WhatsappCloud::TemplateCheck do
  let(:account) { build(:account) }

  def template(status: 'APPROVED', language: 'en_US', format: 'POSITIONAL', **parts)
    components = [
      ({ 'type' => 'HEADER', **parts[:header] } if parts[:header]), { 'type' => 'BODY', 'text' => parts.fetch(:body, 'Hello') },
      ({ 'type' => 'BUTTONS', 'buttons' => parts[:buttons] } if parts[:buttons])
    ].compact
    { 'name' => 'order_update', 'status' => status, 'language' => language, 'parameter_format' => format, 'components' => components }
  end

  def problem(template, processed_params = {}, name: 'order_update', language: 'en_US')
    channel = Channel::Whatsapp.new(account: account, message_templates: Array.wrap(template))
    described_class.new(channel, { 'name' => name, 'language' => language, 'processed_params' => processed_params }).problem
  end

  def words(key, **)
    I18n.t("inclamo.whatsapp_cloud.send_errors.#{key}", name: 'order_update', **)
  end

  def lacks(place, **)
    words('template_value_missing', place: words("places.#{place}", **))
  end

  it 'lets an approved template through, however Meta or 360dialog writes the status and the language' do
    [template, template(status: 'approved'), template(language: 'EN_us'), [template(status: 'REJECTED'), template]].each do |known|
      expect(problem(known)).to be_nil
    end
  end

  it 'refuses a template that is not in the list, in this language or at all' do
    missing = words('template_missing', language: 'en_US')

    expect([problem([]), problem({}), problem(template(language: 'uk')), problem(template(name: 'x').merge('name' => 'other'))]).to all(eq(missing))
  end

  it 'leaves a message that names no template to Chatwoot, which does not send it' do
    expect(problem(template, name: '')).to be_nil
  end

  it 'refuses one Meta has not approved, and names its status' do
    %w[PENDING REJECTED PAUSED DISABLED].each do |status|
      expect(problem(template(status: status))).to eq(words('template_not_approved', status: status))
    end
  end

  # Whoever sent the message reads this, and only an administrator can refresh the list.
  it 'names nothing in the way out that an agent cannot open' do
    texts = %w[template_missing template_not_approved].product(%i[en uk]).map { |key, locale| words(key, locale: locale, language: 'en', status: 'PAUSED') }

    expect(texts).to all(match(/ask an administrator|попросіть адміністратора/))
    expect(texts.grep(/Settings|Налаштування/)).to be_empty
  end

  describe 'the values of the text' do
    let(:numbered) { template(body: 'Order {{1}} comes on {{2}}. {{1}} again.') }
    let(:named) { template(format: 'NAMED', body: 'Hello {{first_name}}, order {{ order }}') }

    it 'are all needed, by their numbers' do
      expect(problem(numbered, { 'body' => { '2' => 'Monday', '1' => '1042' } })).to be_nil
      expect(problem(numbered, { 'body' => { '1' => 1042, '2' => { 'type' => 'date_time', 'fallback_value' => 'Monday' } } })).to be_nil
      expect([problem(numbered), problem(numbered, { 'body' => { '1' => ' ', '2' => 'Monday' } })]).to all(eq(lacks('body', variable: '{{1}}')))
      expect(problem(numbered, { 'body' => { '1' => '1042' } })).to eq(lacks('body', variable: '{{2}}'))
    end

    it 'may come in the older shapes, and under names of their own when they are numbered' do
      expect([problem(numbered, %w[1042 Monday]), problem(numbered, { '1' => '1042', '2' => 'Monday' }),
              problem(numbered, { 'body' => { 'order' => '1042', 'day' => 'Monday' } })]).to all(be_nil)
      expect(problem(numbered, { 'body' => { 'order' => '1042' } })).to eq(lacks('body', variable: '{{2}}'))
    end

    it 'are needed by their names in a template with names' do
      expect(problem(named, { 'body' => { 'first_name' => 'Olena', 'order' => '1042' } })).to be_nil
      expect(problem(named, { 'body' => { 'first_name' => 'Olena', '2' => '1042' } })).to eq(lacks('body', variable: '{{order}}'))
      expect(problem(named, { 'body' => { '1' => 'Olena', '2' => '1042' } })).to eq(lacks('body', variable: '{{first_name}}'))
    end

    it 'are empty when only characters Chatwoot cuts out are given' do
      expect(problem(template(body: 'Hello {{1}}'), { 'body' => { '1' => "<'>" } })).to eq(lacks('body', variable: '{{1}}'))
    end
  end

  describe 'the header' do
    it 'needs its value, or its file with its kind' do
      text = template(header: { 'format' => 'TEXT', 'text' => 'Order {{1}}' })
      photo = template(header: { 'format' => 'IMAGE', 'example' => {} })

      expect(problem(text, { 'header' => { '1' => '1042' } })).to be_nil
      expect(problem(text)).to eq(lacks('header', variable: '{{1}}'))
      expect(problem(photo, { 'header' => { 'media_url' => 'https://a.example/1.png', 'media_type' => 'image' } })).to be_nil
      expect([problem(photo), problem(photo, { 'header' => { 'media_url' => '', 'media_type' => 'image' } })]).to all(eq(lacks('file')))
    end

    it 'needs nothing when its text has no variable' do
      expect(problem(template(header: { 'format' => 'TEXT', 'text' => 'Your order' }))).to be_nil
    end
  end

  describe 'the buttons' do
    let(:buttons) do
      [{ 'type' => 'QUICK_REPLY', 'text' => 'Thanks' }, { 'type' => 'URL', 'text' => 'Site', 'url' => 'https://a.example' },
       { 'type' => 'URL', 'text' => 'Track', 'url' => 'https://a.example/{{1}}' }, { 'type' => 'COPY_CODE', 'text' => 'Copy' }]
    end

    it 'with an address to complete or a code need a value at their own place' do
      track = { 'type' => 'url', 'parameter' => '1042' }
      code = { 'type' => 'copy_code', 'parameter' => 'AUTUMN' }
      known = template(buttons: buttons)

      expect(problem(known, { 'buttons' => [nil, nil, track, code] })).to be_nil
      [{}, { 'buttons' => [code, track] }, { 'buttons' => [nil, nil, track.merge('parameter' => '')] }].each do |params|
        expect(problem(known, params)).to eq(lacks('button', button: 'Track'))
      end
      expect(problem(known, { 'buttons' => [nil, nil, track, code.merge('parameter' => ' ')] })).to eq(lacks('button', button: 'Copy'))
    end

    # What a request leaves of a list with nulls in it.
    it 'may come without the empty places between them' do
      track = { 'type' => 'url', 'parameter' => '1042' }
      code = { 'type' => 'copy_code', 'parameter' => 'AUTUMN' }
      known = template(buttons: buttons)

      expect(problem(known, { 'buttons' => [track, code] })).to be_nil
      expect(problem(known, { 'buttons' => [track.merge('parameter' => ''), code] })).to eq(lacks('button', button: 'Track'))
      expect(problem(known, { 'buttons' => [track] })).to eq(lacks('button', button: 'Copy'))
      expect(problem(known, { 'buttons' => [code] })).to eq(lacks('button', button: 'Track'))
    end

    it 'without either need none' do
      expect(problem(template(buttons: buttons.first(2)))).to be_nil
    end
  end

  it "speaks the account's language, and English when it has no words in it" do
    { 'uk' => 'uk', 'de' => 'en' }.each do |locale, used|
      account.locale = locale
      expect(problem(template(status: 'PAUSED')))
        .to eq(I18n.t('inclamo.whatsapp_cloud.send_errors.template_not_approved', name: 'order_update', status: 'PAUSED', locale: used))
    end
  end

  it 'leaves the values of the message as they were' do
    params = { 'name' => 'order_update', 'language' => 'en_US', 'processed_params' => { '1' => 'a' } }
    described_class.new(Channel::Whatsapp.new(account: account, message_templates: [template(body: '{{1}}')]), params).problem

    expect(params).to eq({ 'name' => 'order_update', 'language' => 'en_US', 'processed_params' => { '1' => 'a' } })
  end
end
