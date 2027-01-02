# frozen_string_literal: true

require 'rails_helper'
require 'socket'

# One request to a marketplace: its headers carry the shop's key and its
# bodies a buyer's messages.
RSpec.describe Inclamo::Marketplaces::Http do
  let(:address) { URI('https://market.example.com/api/dialogs?page=1') }
  let(:errors) { Inclamo::Marketplaces::Error }
  let(:headers) { { 'authorization' => 'Bearer key-for-specs' } }

  def get(uri = address, **)
    described_class.request(:get, uri, headers: headers, **)
  end

  it 'gives the status, the headers and the body, whatever the status' do
    stub_request(:get, address.to_s).with(headers: headers).to_return(status: 403, body: '{"a":1}', headers: { 'X-Request-Id' => '7' })

    expect(get).to have_attributes(status: 403, success?: false, headers: { 'x-request-id' => '7' }, body: '{"a":1}', json: { 'a' => 1 })
  end

  it 'sends a body' do
    stub = stub_request(:post, address.to_s).with(body: '{"text":"Hello"}').to_return(status: 200, body: '{}')

    expect(described_class.request(:post, address, headers: headers, body: '{"text":"Hello"}')).to be_success
    expect(stub).to have_been_requested.once
  end

  it 'sends past instrumentation prepended to Net::HTTP' do
    seen = []
    recorder = Module.new do
      define_method(:request) do |request, body = nil, &block|
        seen << request.path
        super(request, body, &block)
      end
    end
    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *arguments|
      original.call(*arguments).tap { |http| http.singleton_class.prepend(recorder) }
    end
    stub = stub_request(:get, address.to_s).to_return(status: 200, body: '{}')

    get

    expect(stub).to have_been_requested.once
    expect(seen).to be_empty
  end

  it 'writes neither a header nor a body to the log, also when it fails' do
    log = StringIO.new
    allow(Rails).to receive(:logger).and_return(ActiveSupport::Logger.new(log, level: :debug))
    stub_request(:post, address.to_s).to_return({ status: 200, body: 'answer-for-specs' }, { status: 500, body: 'answer-for-specs' }).then.to_timeout

    said = Array.new(3) do
      described_class.request(:post, address, headers: headers, body: 'question-for-specs').tap(&:json)
    rescue Inclamo::Marketplaces::Error => e
      "#{e.class} #{e.message} #{e.cause.inspect}"
    end

    expect(said).to all(be_a(String))
    expect("#{log.string} #{said.join(' ')}").not_to match(/for-specs|market\.example/)
  end

  it 'does not show the body of an answer that is printed' do
    stub_request(:get, address.to_s).to_return(status: 200, body: 'answer-for-specs')

    expect("#{get} #{get.inspect}").not_to include('answer-for-specs')
  end

  describe 'an answer' do
    def answer(body: '', headers: {})
      described_class::Answer.new(status: 200, headers: headers, body: body)
    end

    it 'loses half an emoji that a platform cut in two, and nothing around it' do
      { '\ud83d' => "\uFFFD", 'a\uDE00 b' => "a\uFFFD b", '\ud83d\ud83d\ude00' => "\uFFFD\u{1F600}", '\ud83d\u0041' => "\uFFFDA",
        '\\\\ud83d' => '\ud83d', '\n\u0456\ud83d\ude00' => "\n\u0456\u{1F600}" }.each do |written, read|
        expect(answer(body: %({"name":"#{written}"})).json).to eq('name' => read), written
      end
    end

    it 'is JSON of an object or a list, and nothing else' do
      expect(answer(body: '[1]').json).to eq([1])
      expect(answer(body: '{"name":"Крамниця"}'.b).json).to eq('name' => 'Крамниця')
      expect(answer(body: "{\"name\":\"\xFFa\"}".b).json).to eq('name' => "\uFFFDa")
      ['', '<html>', '"ok"', '1', 'null', '{"a":'].each do |body|
        expect { answer(body: body).json }.to raise_error(errors::InvalidResponse), "for #{body.inspect}"
      end
    end

    it 'may hold half an emoji, which costs nothing but itself' do
      said = ->(text) { answer(body: %({"text":"#{text}"})).json['text'] }

      expect(said.call('a \ud83d')).to eq("a \uFFFD")
      expect(said.call('\uDE00 b')).to eq("\uFFFD b")
      expect(said.call('\ud83d\ud83d\ude00')).to eq("\uFFFD\u{1F600}")
      expect(said.call('\ud83d\ude00 \u0456')).to eq("\u{1F600} \u0456")
      # A backslash somebody wrote, and the letters after it.
      expect(said.call('\\\\ud83d')).to eq('\ud83d')
    end

    it 'names the seconds to wait, given as a number or a time' do
      freeze_time do
        expect(answer(headers: { 'retry-after' => '40' }).retry_after).to eq(40)
        expect(answer(headers: { 'retry-after' => 90.seconds.from_now.httpdate }).retry_after).to be_between(89, 90)
        expect(answer(headers: { 'retry-after' => 1.hour.ago.httpdate }).retry_after).to eq(0)
        expect([answer.retry_after, answer(headers: { 'retry-after' => 'soon' }).retry_after]).to all(be_nil)
      end
    end
  end

  # Over a real connection, which WebMock would stand in for.
  describe 'a failure on the way' do
    around do |example|
      WebMock.disable!
      example.run
    ensure
      WebMock.enable!
    end

    # The platform's place: does with each connection what the block says, and
    # counts them.
    def serving(answer, wait: 0, hold: false)
      server = TCPServer.new('127.0.0.1', 0)
      taken = []
      thread = Thread.new do
        loop do
          connection = server.accept
          taken << connection
          connection.readpartial(4096)
          sleep(wait)
          connection.write(answer)
          hold ? sleep : connection.close
        end
      end
      yield URI("http://127.0.0.1:#{server.addr[1]}/dialogs"), taken
    ensure
      thread&.kill
      server&.close
    end

    def http(body, length: body.bytesize, headers: '')
      "HTTP/1.1 200 OK\r\nContent-Length: #{length}\r\n#{headers}\r\n#{body}"
    end

    it 'leaves a good answer alone' do
      serving(http('[1]')) { |uri| expect(get(uri).json).to eq([1]) }
    end

    it 'knows that a request was never sent when no connection could be opened' do
      closed = TCPServer.new('127.0.0.1', 0)
      port = closed.addr[1]
      closed.close

      expect { get(URI("http://127.0.0.1:#{port}/")) }.to raise_error(an_instance_of(errors::Unreachable)) { |error| expect(error).not_to be_outcome_unknown }
      expect { get(time_limit: 0) }.to raise_error(an_instance_of(errors::Unreachable))
    end

    it 'does not know what became of a request whose connection broke off, and does not repeat it' do
      serving('') do |uri, taken|
        expect { get(uri) }.to raise_error(an_instance_of(errors::Unavailable), &:outcome_unknown?)
        expect(taken.size).to eq(1)
      end
    end

    it 'does not take an answer cut short for a whole one' do
      serving(http('[1, 2', length: 100)) { |uri| expect { get(uri) }.to raise_error(an_instance_of(errors::Unavailable)) }
    end

    it 'does not read what is not HTTP, or is packed badly' do
      serving("no such protocol\r\n\r\n") { |uri| expect { get(uri) }.to raise_error(an_instance_of(errors::InvalidResponse)) }
      serving(http('not gzip', headers: "Content-Encoding: gzip\r\n")) do |uri|
        expect { get(uri) }.to raise_error(an_instance_of(errors::InvalidResponse))
      end
    end

    it 'stops at an answer larger than allowed, packed or not' do
      serving(http('a' * 2000)) { |uri| expect { get(uri, size_limit: 1000) }.to raise_error(an_instance_of(errors::InvalidResponse)) }
      packed = ActiveSupport::Gzip.compress('a' * 2_000_000)
      serving(http(packed, headers: "Content-Encoding: gzip\r\n")) do |uri|
        expect { get(uri, size_limit: 1_000_000) }.to raise_error(an_instance_of(errors::InvalidResponse), /larger/)
        expect(get(uri).body.bytesize).to eq(2_000_000)
      end
    end

    it 'has one time limit for the whole of it: an answer that begins late and then stalls does not get it twice' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      serving(http('[1', length: 100), wait: 0.8, hold: true) do |uri|
        expect { get(uri, time_limit: 1) }.to raise_error(an_instance_of(errors::Timeout), &:outcome_unknown?)
      end

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1.5
    end
  end
end
