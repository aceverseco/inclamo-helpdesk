# frozen_string_literal: true

require 'rails_helper'

# The one call to Google: its body holds the client's secret and the person's
# code, and its answer who they are, so nothing instrumenting Net::HTTP
# (Sentry's spans record the body) sees it.
RSpec.describe Inclamo::GoogleSignIn::Exchange do
  around do |example|
    with_modified_env(INCLAMO_GOOGLE_CLIENT_ID: 'client-id-for-specs', INCLAMO_GOOGLE_CLIENT_SECRET: 'client-secret-for-specs',
                      FRONTEND_URL: 'https://helpdesk.example.test/') { example.run }
  end

  it 'asks for the token with the code and the client, past instrumentation prepended to Net::HTTP' do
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
    asked = stub_request(:post, 'https://oauth2.googleapis.com/token')
            .with(body: { code: 'code-for-specs', client_id: 'client-id-for-specs', client_secret: 'client-secret-for-specs',
                          redirect_uri: 'https://helpdesk.example.test/inclamo/google/callback', grant_type: 'authorization_code' })
            .to_return(status: 200, body: { id_token: 'a-token' }.to_json)

    expect(described_class.identity_token('code-for-specs')).to eq('a-token')

    expect(asked).to have_been_requested.once
    expect(seen).to be_empty
  end
end
