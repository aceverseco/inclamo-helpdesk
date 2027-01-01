# frozen_string_literal: true

# A marketplace of the specs' own, for what no platform in use can show. It
# asks no network: `shops` says which key belongs to which shop number (nil
# where the platform does not tell it), `failure` is raised in place of an
# answer, `calls` holds what was asked for. Every key and number is made up.
class Inclamo::Marketplaces::TestAdapter < Inclamo::Marketplaces::Adapter
  KEY = 'test'

  class << self
    attr_accessor :shops, :failure, :other_side, :signs_in
    attr_reader :calls

    def reset!
      @shops = {}
      @failure = nil
      @other_side = :buyer
      @signs_in = false
      @calls = []
    end

    def key
      KEY
    end

    def title(_site = nil)
      'Test Market'
    end

    def counterpart
      other_side
    end

    def credential_fields
      return [] if oauth?

      field = Inclamo::Marketplaces::Values::Field
      [field.new(name: 'token', secret: true, required: true, kind: :text),
       field.new(name: 'credential_expires_on', secret: false, required: true, kind: :date)]
    end

    def feeds(_connection)
      [Inclamo::Marketplaces::Values::Feed.new(key: 'orders', seconds: 60),
       Inclamo::Marketplaces::Values::Feed.new(key: 'reviews', seconds: 900, optional: true, public: true)]
    end

    # The first dialog that names a shop decides: '101:7' is dialog 7 of shop 101.
    def own_account(thread_ids)
      thread_ids.filter_map { |id| id.to_s[/\A(\d+):\d+\z/, 1] }.first
    end

    def rules
      Inclamo::Marketplaces::Rules.new(text_limit: 100, split: false, links: false, contacts: false, forbidden: ['<'],
                                       replacements: { '<' => ' less ' }, file_types: [], file_size: 0, files_per_reply: 0,
                                       automatic_texts: [:greeting])
    end

    def requests_per_minute
      60
    end

    def oauth?
      signs_in
    end
  end
  reset!

  def check
    self.class.calls << [:check, purpose, credential('token')]
    raise self.class.failure if self.class.failure

    number = self.class.shops.fetch(credential('token')) { raise Inclamo::Marketplaces::Error::Unauthorized, 'test answered 401' }
    Identity.new(external_account_id: number, name: nil, expires_at: nil)
  end
end

# The test marketplace on the list of platforms, offered beside Prom.
RSpec.shared_context 'with the test marketplace' do
  let(:test_market) { Inclamo::Marketplaces::TestAdapter }

  around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'prom, test') { example.run } }

  before do
    stub_const('Inclamo::Marketplaces::ADAPTERS',
               Inclamo::Marketplaces::ADAPTERS.merge('test' => 'Inclamo::Marketplaces::TestAdapter'))
    test_market.reset!
  end
end
