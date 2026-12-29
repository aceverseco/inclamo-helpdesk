# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/monomarket_requests')

# monomarket's support requests: the key, its last day and the replies. How the
# requests are read is in monomarket_reading_spec.rb. Every number, name and key
# is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Monomarket do
  include MonomarketRequests

  let(:key) { 'monomarket-key-for-specs' }
  let(:connection) { build(:inclamo_marketplace_connection, platform: 'monomarket', credentials: { 'token' => key }) }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:values) { Inclamo::Marketplaces::Values }
  let(:address) { MonomarketRequests::ADDRESS }

  around do |example|
    with_modified_env(INCLAMO_MARKETPLACE_MONOMARKET_URL: address, INCLAMO_E2E: nil) { example.run }
  end

  before { stub_monomarket }

  def platform_answers(how)
    case how
    when :dialogs then tickets << ticket('1')
    when :wrong_key then next_answers[:list] << problem(401)
    when :no_right then next_answers[:list] << problem(403)
    when :throttled then next_answers[:list] << problem(429, headers: { 'Retry-After' => '30' })
    when :broken then next_answers[:list] << problem(503)
    when :silent then next_answers[:list] << Net::ReadTimeout
    when :nonsense then next_answers[:list] << { status: 200, body: '<html>Sign in</html>' }
    end
  end

  def adapter(purpose: :reply)
    Inclamo::Marketplaces.adapter(connection, purpose: purpose)
  end

  # The error a call raises, with all that could be read out of it.
  def failure
    yield
    nil
  rescue errors => e
    expect("#{e.message} #{e.inspect} #{e.cause.inspect}").not_to match(/#{key}|In the words|Good day/)
    e
  end

  it_behaves_like 'a marketplace adapter'

  it 'is the support that writes, one list every two minutes, and no automatic text' do
    expect(described_class).to have_attributes(counterpart: :platform_support, title: 'monomarket', oauth?: false, author_roles?: true,
                                               reopens?: true, key_days: 180, requests_per_minute: nil)
    expect(described_class.channel(nil)).to eq('monomarket')
    expect(described_class.feeds(connection).map(&:to_h)).to eq([{ key: 'threads', seconds: 120, optional: false, public: false, right: nil }])
    expect(described_class.credential_fields.map(&:to_h)).to eq([{ name: 'token', secret: true, required: true, kind: :text },
                                                                 { name: 'credential_expires_on', secret: false, required: true, kind: :date }])
    expect(described_class.rules).to have_attributes(text_limit: 1000, split: true, links: true, contacts: true, files_per_reply: 10,
                                                     file_size: 5.megabytes, files_need_text: true, automatic_texts: [])
  end

  describe 'the address' do
    def base_url(value, **env)
      with_modified_env(INCLAMO_MARKETPLACE_MONOMARKET_URL: value, **env) { [described_class.base_url, described_class.configured?] }
    end

    it "is the operator's, over https only" do
      expect(base_url('https://api.example.com')).to eq(['https://api.example.com', true])
      expect(base_url(" https://api.example.com/seller/ \n")).to eq(['https://api.example.com/seller', true])
      [nil, '', ' ', 'http://api.example.com', 'api.example.com', 'https://', 'https:///v1', 'ftp://api.example.com', 'https://a b',
       'https://user:secret@api.example.com', 'https://api.example.com/?key=1', 'https://api.example.com/#top'].each do |value|
        expect(base_url(value)).to eq([nil, false]), value.inspect
      end
    end

    it 'may be a stand-in without https in the end-to-end environment only' do
      expect(base_url('http://stand-in.test/monomarket', INCLAMO_E2E: '1')).to eq(['http://stand-in.test/monomarket', true])
      expect(base_url('http://stand-in.test/monomarket', INCLAMO_E2E: nil)).to eq([nil, false])
    end

    it 'is what the platform is not offered without, and the log says so once' do
      Inclamo::Marketplaces.instance_variable_get(:@reported).delete('monomarket')
      allow(Rails.logger).to receive(:warn)
      offered = lambda do |value|
        with_modified_env(INCLAMO_MARKETPLACES: 'monomarket,prom', INCLAMO_MARKETPLACE_MONOMARKET_URL: value) { Inclamo::Marketplaces.offered }
      end

      expect([offered.call(nil), offered.call('http://api.example.com'), offered.call('https://api.example.com')])
        .to eq([['prom'], ['prom'], %w[monomarket prom]])
      expect(Rails.logger).to have_received(:warn).with(/names "monomarket", whose address \(INCLAMO_MARKETPLACE_MONOMARKET_URL\) is not set/).once
    end

    it 'was taken away: a shop connected before gets no answer, and its key is not to blame' do
      with_modified_env(INCLAMO_MARKETPLACE_MONOMARKET_URL: nil) do
        expect(failure { adapter(purpose: :check).check }).to be_an_instance_of(errors::Unreachable)
        expect(failure { adapter.deliver(row, unit) }).to have_attributes(class: errors::Unreachable, outcome_unknown?: false)
      end
      expect(asked).to be_empty
    end
  end

  describe '#check' do
    def check
      adapter(purpose: :check).check
    end

    it 'reads one request with the key, and is told nothing of the shop' do
      tickets.push(ticket('2'), ticket('1'))

      expect(check).to have_attributes(external_account_id: nil, name: nil, expires_at: nil)
      expect(asked).to match([include(call: :list, method: :get, query: { 'limit' => '1' })])
      expect(asked.first[:headers]).to include('Authorization' => "Bearer #{key}", 'X-Flow-Id' => match(/\A\h{8}(-\h{4}){3}-\h{12}\z/))
    end

    it 'takes the key of a shop without requests' do
      expect(check).to be_a(values::Identity)
    end

    it "keeps monomarket's words about a refusal out of the message, and names the call it can be found by" do
      next_answers[:list] << problem(400, 'Невалідний параметр запиту.')

      error = failure { check }

      expect(error).to have_attributes(class: errors::Refused, reason: 'Невалідний параметр запиту.', http_status: 400)
      expect(error.message).to eq("monomarket answered 400 (X-Flow-ID #{asked.first[:headers]['X-Flow-Id']})")
    end

    it 'keeps the status and the time to wait of each error' do
      { 401 => errors::Unauthorized, 403 => errors::Forbidden, 429 => errors::Throttled, 503 => errors::Unavailable, 504 => errors::Unavailable,
        302 => errors::InvalidResponse }.each do |status, error|
        next_answers[:list] << problem(status, headers: { 'Retry-After' => '40' })

        expect(failure { check }).to have_attributes(class: error, http_status: status, message: /\(X-Flow-ID \h{8}-/)
      end
      next_answers[:list] << problem(429, headers: { 'Retry-After' => '40' })
      expect(failure { check }.retry_after).to eq(40)
    end

    it 'does not take JSON of another form for an answer' do
      ['[]', '{}', '{"items":null}', '{"items":{}}', '"ok"', 'null', ''].each do |body|
        next_answers[:list] << { status: 200, body: body }

        expect(failure { check }).to be_an_instance_of(errors::InvalidResponse), body.inspect
      end
    end

    it 'refuses a key no header can carry without asking' do
      ["monomarket-key\nX-Other: 1", 'ключ', 'monomarket key', ''].each do |token|
        connection.credentials = { 'token' => token }

        expect { check }.to raise_error(errors::Unauthorized), token.inspect
      end
      expect(asked).to be_empty
    end
  end

  # The day is of monomarket's calendar: at this moment it is the 28th in
  # Kyiv and still the 27th in UTC.
  describe 'the day the key ends' do
    before { travel_to(Time.utc(2026, 12, 27, 23, 0)) }

    def day(value)
      entered = Inclamo::Marketplaces::EnteredKey.new(platform: 'monomarket', credentials: { 'token' => key }, expires_on: value)
      entered.check!
      entered.expires_on
    rescue Inclamo::Marketplaces::Refusal => e
      [e.code, e.field]
    end

    it 'is 1 to 180 days ahead' do
      expect(day('2026-12-29')).to eq(Date.new(2026, 12, 29))
      expect(day('2027-06-26')).to eq(Date.new(2027, 6, 26))
      expect(asked.size).to eq(2)
    end

    it 'is refused before monomarket is asked when it is today, past, or more than 180 days ahead' do
      expect(%w[2026-12-28 2026-12-27 2025-12-29 2027-06-27 2027-12-28].map { |value| day(value) })
        .to all(eq([:day_impossible, 'credential_expires_on']))
      expect(asked).to be_empty
    end

    it 'is needed, and has to be a day' do
      expect([nil, '', '2027-02-30', '29.12.2026'].map { |value| day(value) }).to all(eq([:field_missing, 'credential_expires_on']))
      expect(asked).to be_empty
    end

    it 'is looked at too when only the day of a connected shop changes' do
      connection.update!(credential_expires_on: Date.new(2027, 1, 10))
      change = lambda do |value|
        Inclamo::Marketplaces::ReplaceCredentials.call(connection: connection.reload, credentials: {}, expires_on: value)
      end

      expect { change.call('2027-06-27') }.to raise_error(Inclamo::Marketplaces::Refusal, 'day_impossible')
      expect(connection.reload.credential_expires_on).to eq(Date.new(2027, 1, 10))
      expect(change.call('2027-06-26').credential_expires_on).to eq(Date.new(2027, 6, 26))
    end

    it 'has no such limit on a platform that names none' do
      prom = Inclamo::Marketplaces::EnteredKey.new(platform: 'prom', credentials: { 'token' => key }, expires_on: '2025-01-01')

      expect(prom.expires_on).to eq(Date.new(2025, 1, 1))
    end
  end

  # As the engine gives them: a row of a dialog, and the files of a reply.
  def row(closed: false)
    Struct.new(:site, :kind, :external_id, :closed, :read_marker).new('', 'support', '3415872', closed, nil)
  end

  def file(name = 'lamp.png', type = 'image/png', content = 'lamp', size: content.bytesize)
    Struct.new(:name, :content_type, :size, :content) do
      def open
        yield StringIO.new(content)
      end
    end.new(name, type, size, content)
  end

  def unit(text = 'Good day', files: [])
    values::Unit.new(kind: files.any? ? :text_with_files : :text, text: text, files: files)
  end

  describe '#plan' do
    def plan(text, files = [])
      adapter.plan(Struct.new(:text, :files).new(text, files))
    end

    it 'is one message up to 1,000 characters, and two from there' do
      expect(plan('a' * 1000).map { |one| [one.kind, one.text.size, one.files] }).to eq([[:text, 1000, []]])
      expect(plan('a' * 1001).map { |one| one.text.size }).to eq([1000, 1])
      # However monomarket counts: a pair of surrogates is one character or two.
      expect(plan('😀' * 501).map { |one| one.text.size }).to eq([500, 1])
      expect(plan(' ')).to eq([])
    end

    it 'keeps the order of a long text and cuts it between sentences' do
      text = Array.new(100) { |n| "This is sentence #{n}." }.join(' ')

      parts = plan(text).map(&:text)

      expect(parts.size).to eq(3)
      expect(parts.join(' ')).to eq(text)
      expect(parts).to all(end_with('.'))
    end

    # What monomarket may refuse goes first: then nothing of the reply has left.
    it 'sends the files with the text, and with the first part of a divided one' do
      files = [file, file('act.pdf', 'application/pdf')]

      expect(plan('Good day', files).map(&:to_h)).to eq([{ kind: :text_with_files, text: 'Good day', files: files }])
      expect(plan('a' * 2500, files).map { |one| [one.kind, one.text.size, one.files.size] })
        .to eq([[:text_with_files, 1000, 2], [:text, 1000, 0], [:text, 500, 0]])
    end

    # What a reply may hold is checked before it is cut (send_service_monomarket_spec.rb).
    it 'refuses files without a text, for a reason of ours' do
      [nil, '', " \n"].each { |text| expect(failure { plan(text, [file]) }.reason).to eq(:text_required) }
    end
  end

  describe '#deliver' do
    def deliver(one = unit, thread: row)
      adapter.deliver(thread, one)
    end

    def outcome(answer, one = unit)
      next_answers[:send] << answer
      failure { deliver(one) }.then { |error| [error.class, error.outcome_unknown?] }
    end

    it 'writes into the request and gives the number of the message' do
      expect(deliver).to eq(values::Delivery.new(external_id: 'sent-1', state: :accepted, reason: nil))

      expect(asked).to match([include(call: :send, id: '3415872', body: '{"message":"Good day"}')])
      expect(asked.first[:headers]).to include('Content-Type' => 'application/json', 'Authorization' => "Bearer #{key}")
    end

    it 'sends a text and its files in one message, each file under its own name and type' do
      deliver(unit('Ось акт і фото', files: [file("акт \"1\"\r\n.pdf", 'application/pdf', "%PDF\r\n\xFF".b), file('lamp.webp', 'image/webp')]))

      sent = asked.first
      form = Rack::Multipart.parse_multipart({ 'rack.input' => StringIO.new(sent[:body]), 'CONTENT_TYPE' => sent[:headers]['Content-Type'],
                                               'CONTENT_LENGTH' => sent[:body].bytesize.to_s })
      expect(form.keys).to eq(%w[payload files])
      expect(JSON.parse(form['payload'])).to eq('message' => 'Ось акт і фото')
      parts = sent[:body].b.split(/\r\n--inclamo|\A--inclamo/n)
      expect(parts.filter_map { |part| part[/name="(?:payload|files)".*?\r\n\r\n/mn]&.dup&.force_encoding('UTF-8') }).to match(
        [%(name="payload"\r\nContent-Type: application/json\r\n\r\n),
         %(name="files"; filename="акт _1___.pdf"\r\nContent-Type: application/pdf\r\n\r\n),
         %(name="files"; filename="lamp.webp"\r\nContent-Type: image/webp\r\n\r\n)]
      )
      expect(parts.third).to end_with("%PDF\r\n\xFF".b)
    end

    it 'gives files more time than a text' do
      allow(Inclamo::Marketplaces::Http).to receive(:request).and_call_original

      deliver
      deliver(unit(files: [file]))

      limits = [10, 60].map { |seconds| satisfy { |given| given[:time_limit] == seconds } }
      limits.each { |limit| expect(Inclamo::Marketplaces::Http).to have_received(:request).with(:post, anything, limit).once }
    end

    it 'says of each refusal that nothing was sent' do
      expect(outcome(problem(409))).to eq([errors::ThreadClosed, false])
      [413, 415, 422, 400].each { |status| expect(outcome(problem(status))).to eq([errors::Refused, false]) }
      expect(outcome(problem(401))).to eq([errors::Unauthorized, false])
      expect(outcome(problem(403))).to eq([errors::Forbidden, false])
      expect(outcome(problem(404))).to eq([errors::NotFound, false])
      expect(outcome(problem(429, headers: { 'Retry-After' => '7' }))).to eq([errors::Throttled, false])
    end

    it "gives monomarket's words about files it did not take, and none where there are none" do
      next_answers[:send].push(problem(422, "Файли  не пройшли\nперевірку."), { status: 413, body: '<html>Request Entity Too Large</html>' },
                               problem(415))

      expect(Array.new(3) { failure { deliver(unit(files: [file])) }.reason })
        .to eq(['Файли не пройшли перевірку.', nil, 'In the words of monomarket'])
    end

    it 'does not know what became of a reply without a clear answer' do
      [problem(503), problem(504), problem(500), Net::ReadTimeout, Errno::ECONNRESET, { status: 201, body: 'created' },
       { status: 201, body: '{"id":null}' }].each do |answer|
        expect(outcome(answer).last).to be(true), answer.inspect
      end
    end

    it 'asks first whether a request known as closed is open again, and only then sends' do
      tickets << ticket('3415872', status: 'CLOSED')
      expect(failure { deliver(thread: row(closed: true)) }).to be_an_instance_of(errors::ThreadClosed)
      expect(calls).to eq([:request])

      tickets.first[:status] = 'OPEN'
      expect(deliver(thread: row(closed: true)).external_id).to eq('sent-1')
      expect(calls).to eq([:request, :request, :send])
    end

    it 'has not sent anything when that question gets no answer' do
      [Net::ReadTimeout, problem(503), problem(429)].each do |answer|
        next_answers[:request] << answer

        expect(failure { deliver(thread: row(closed: true)) }).to have_attributes(outcome_unknown?: false)
      end
      expect(calls).to eq([:request] * 3)
    end

    it 'leaves the path of support requests for no name of a request' do
      ['..', '.', '', nil].each { |name| expect { adapter.deliver(row.tap { |one| one.external_id = name }, unit) }.to raise_error(errors::NotFound) }
      expect(asked).to be_empty

      stub = stub_request(:post, "#{address}/v1/support-requests/..%2F..%2Forders%3Fa/messages").to_return(status: 404)
      expect { adapter.deliver(row.tap { |one| one.external_id = '../../orders?a' }, unit) }.to raise_error(errors::NotFound)
      expect(stub).to have_been_requested
    end
  end

  it 'finds its own reply again by the text, with files or without' do
    message = values::RemoteMessage.new(external_id: '7', author: :shop, text: "Good  day\n", label: nil, files: [], written_at: Time.current,
                                        edited_at: nil, delivery: nil, reason: nil, subject: nil)

    expect([adapter.fingerprint(unit), adapter.fingerprint(unit(files: [file]))]).to all(eq(adapter.fingerprint(message)))
  end

  # Ten shops at one moment. monomarket takes 60 lists, 120 looks at messages
  # and 30 replies of each in a minute.
  describe 'the calls of a minute' do
    let(:shops) do
      Array.new(10) do |n|
        create(:inclamo_marketplace_connection, platform: 'monomarket', credentials: { 'token' => "#{key}-#{n}" })
      end
    end
    let(:thread) { row.tap { |one| one.external_id = '1' } }

    before do
      freeze_time
      tickets << ticket('1', messages: [message(1, Time.current)])
    end

    # How many times it went before we held a call back ourselves.
    def until_held(limit = 200)
      (1..limit).each { yield }
      nil
    rescue errors::OverBudget => e
      expect(e.retry_after).to be_between(1, 60)
      calls.tally
    end

    def of(shop, purpose)
      Inclamo::Marketplaces.adapter(shop, purpose: purpose)
    end

    def by_call
      asked.group_by { |one| [one[:headers]['Authorization'], one[:call]] }.transform_values(&:size)
    end

    it 'stay under four fifths of each limit for each shop, and listing keeps no reply waiting' do
      shops.each do |shop|
        until_held { of(shop, :poll).list(nil, cursor: nil) }
        until_held { of(shop, :poll).read(thread, since: 1.day.ago) }
        # The look of a reply at the request goes on where a reading has to stop,
        until_held { of(shop, :reply).read(thread, since: 1.day.ago) }
      end
      # and the replies have a count of their own.
      shops.each { |shop| until_held { of(shop, :reply).deliver(thread, unit) } }

      expect(by_call.size).to eq(40)
      { list: 38, request: 48, messages: 48, send: 24 }.each do |call, most|
        expect(by_call.select { |(_, name), _| name == call }.values).to eq([most] * 10), call.to_s
      end
    end

    # The whole count of a shop, with nothing to stop it but these limits.
    it 'does not count a call that the platform keeps back itself' do
      shop = shops.first
      next_answers[:list] << problem(429, headers: { 'Retry-After' => '30' })
      expect { of(shop, :poll).list(nil, cursor: nil) }.to raise_error(an_instance_of(errors::Throttled))

      50.times { expect { of(shop, :poll).list(nil, cursor: nil) }.to raise_error(an_instance_of(errors::Throttled)) }
      expect(calls).to eq([:list])
      expect(of(shop, :reply).deliver(thread, unit).external_id).to eq('sent-1')

      travel(30.seconds)
      expect(until_held { of(shop, :poll).list(nil, cursor: nil) }).to eq(list: 38, send: 1)
    end

    it 'are counted over any sixty seconds, not from the start of a minute' do
      shop = shops.first
      20.times { of(shop, :reply).deliver(thread, unit) }
      travel(40.seconds)
      4.times { of(shop, :reply).deliver(thread, unit) }
      expect { of(shop, :reply).deliver(thread, unit) }.to raise_error(errors::OverBudget) { |error| expect(error.retry_after).to eq(20) }

      travel(21.seconds)
      20.times { of(shop, :reply).deliver(thread, unit) }
      expect { of(shop, :reply).deliver(thread, unit) }.to raise_error(errors::OverBudget)
      expect(asked.size).to eq(44)
    end
  end
end
