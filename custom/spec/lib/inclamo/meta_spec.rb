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
end
