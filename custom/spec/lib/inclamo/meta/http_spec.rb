# frozen_string_literal: true

require 'rails_helper'
require 'socket'

RSpec.describe Inclamo::Meta::Http do
  def get(uri, time_limit: 5)
    described_class.get(uri, headers: { 'Accept' => 'application/json' }, time_limit: time_limit)
  end

  # The address carries the proof of the app's secret: nothing instrumenting
  # Net::HTTP (Sentry's spans record the query) sees it.
  it 'sends past instrumentation prepended to Net::HTTP' do
    address = URI('https://graph.facebook.com/v25.0/1/media?appsecret_proof=proof-for-specs')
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
    stub = stub_request(:get, address.to_s).to_return(status: 200, body: '{"data":[]}')

    expect(get(address)).to eq([200, '{"data":[]}'])
    expect(stub).to have_been_requested.once
    expect(seen).to be_empty
  end

  it 'sends the form of a POST past it too' do
    address = URI('https://graph.facebook.com/v25.0/1/subscribed_apps')
    seen = []
    recorder = Module.new do
      define_method(:request) do |request, body = nil, &block|
        seen << request.body
        super(request, body, &block)
      end
    end
    allow(Net::HTTP).to receive(:new).and_wrap_original do |original, *arguments|
      original.call(*arguments).tap { |http| http.singleton_class.prepend(recorder) }
    end
    stub = stub_request(:post, address.to_s).with(body: { 'subscribed_fields' => 'messages,feed' })
                                            .to_return(status: 200, body: '{"success":true}')

    answer = described_class.post(address, form: { subscribed_fields: 'messages,feed' }, headers: { 'Accept' => 'application/json' },
                                           time_limit: 5)

    expect(answer).to eq([200, '{"success":true}'])
    expect(stub).to have_been_requested.once
    expect(seen).to be_empty
  end

  # Over a real connection, which WebMock would stand in for.
  describe 'the time limit' do
    around do |example|
      WebMock.disable!
      example.run
    ensure
      WebMock.enable!
    end

    # Meta's place: sends the headers and `sent` of a hundred bytes after `wait` seconds.
    def answering(wait:, sent:)
      server = TCPServer.new('127.0.0.1', 0)
      thread = Thread.new do
        connection = server.accept
        sleep(wait)
        connection.write("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\n#{'a' * sent}")
        sleep
      end
      yield URI("http://127.0.0.1:#{server.addr[1]}/listing")
    ensure
      thread&.kill
      server&.close
    end

    it 'leaves an answer in time alone' do
      answering(wait: 0, sent: 100) { |uri| expect(get(uri)).to eq([200, 'a' * 100]) }
    end

    it 'is for the whole of the call: an answer that begins late and then stalls does not get it twice' do
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

      answering(wait: 0.8, sent: 50) do |uri|
        expect { get(uri, time_limit: 1) }.to raise_error(an_instance_of(Inclamo::Meta::Error).and(have_attributes(status: 'unavailable', timed_out?: true)))
      end

      expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 1.5
    end
  end
end
