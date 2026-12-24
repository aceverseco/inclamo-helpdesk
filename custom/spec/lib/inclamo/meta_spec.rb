# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::Meta do
  it "reads Meta's own Graph outside the end-to-end environment" do
    with_modified_env(INCLAMO_META_GRAPH_URL: 'http://stand-in.test', INCLAMO_E2E: nil) do
      expect(described_class.graph_url).to eq('https://graph.facebook.com/v25.0')
    end
    with_modified_env(INCLAMO_META_GRAPH_URL: nil, INCLAMO_E2E: '1') do
      expect(described_class.graph_url).to eq('https://graph.facebook.com/v25.0')
    end
    with_modified_env(INCLAMO_META_GRAPH_URL: 'http://stand-in.test', INCLAMO_E2E: '1') do
      expect(described_class.graph_url).to eq('http://stand-in.test/v25.0')
    end
  end

  it 'has a token of the app only when it has both its id and its secret' do
    tokens = [['1', 's'], [1, 's'], ['', 's'], ['1', nil]].map do |id, secret|
      allow(GlobalConfigService).to receive(:load).with('FB_APP_ID', '').and_return(id)
      allow(GlobalConfigService).to receive(:load).with('FB_APP_SECRET', '').and_return(secret)
      described_class.app_token
    end

    expect(tokens).to eq(['1|s', '1|s', nil, nil])
  end
end
