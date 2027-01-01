# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_calls')
require Rails.root.join('custom/spec/support/marketplace_test_dialogs')
require Rails.root.join('custom/spec/support/marketplace_test_sending')

# A marketplace of the specs' own, for what no platform in use can show. It
# asks no network: `shops` says which key belongs to which shop number (nil
# where the platform does not tell it), `failure` is raised in place of an
# answer, `calls` holds what was asked for. Every key and number is made up.
#
# With `signs_in` it has a sign-in in place of a key: `sites` are the countries
# it is offered for, `grants` says what a code brings and `renewals` what the
# next renewals do, in turn, each Tokens (test_tokens below) or an Error to
# raise; `shops` then goes by the access token.
#
# `unique_dialogs`: a dialog's number is one on the whole platform; `buyer_opens`:
# only the buyer opens a conversation; `dies_unused`: a key dies without use.
class Inclamo::Marketplaces::TestAdapter < Inclamo::Marketplaces::Adapter
  # `dialogs` are what its shops have to read.
  include Inclamo::Marketplaces::TestDialogs::Reading
  # `sending` is how it takes a reply.
  include Inclamo::Marketplaces::TestSending::Delivering

  KEY = 'test'

  class << self
    attr_accessor :shops, :failure, :other_side, :signs_in, :sites, :grants, :renewals, :unique_dialogs, :buyer_opens, :dies_unused
    attr_reader :calls, :dialogs, :sending

    def reset!
      @shops = {}
      @failure = nil
      @other_side = :buyer
      @signs_in = false
      @sites = { 'ua' => 'Test Market UA' }
      @grants = {}
      @renewals = []
      @unique_dialogs = @buyer_opens = @dies_unused = false
      @calls = []
      @dialogs = Inclamo::Marketplaces::TestDialogs.new
      @sending = Inclamo::Marketplaces::TestSending.new(@dialogs)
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
    def own_account(thread_ids, _known = nil)
      thread_ids.filter_map { |id| id.to_s[/\A(\d+):\d+\z/, 1] }.first
    end

    def thread_ids_unique?
      unique_dialogs
    end

    def opens_conversation?(message)
      buyer_opens ? message.author == :buyer : super
    end

    def key_dies_unused?
      dies_unused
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

    def countries
      return [] unless oauth?

      sites.map { |code, title| Inclamo::Marketplaces::Values::Country.new(code: code, title: title) }
    end
  end
  reset!

  def check
    key = credential(self.class.oauth? ? 'access_token' : 'token')
    self.class.calls << [:check, purpose, key]
    raise self.class.failure if self.class.failure

    number = self.class.shops.fetch(key) { raise Inclamo::Marketplaces::Error::Unauthorized, 'test answered 401' }
    Identity.new(external_account_id: number, name: nil, expires_at: nil)
  end

  def keep_alive
    asked(:keep_alive)
  end

  def authorize_url(state)
    "https://#{connection.country}.test-market.example/sign-in?#{{ state: state }.to_query}"
  end

  def exchange(code)
    self.class.calls << [:exchange, connection.country, code]
    given(self.class.grants.fetch(code) { Inclamo::Marketplaces::Error::Unauthorized.new('test answered 401') })
  end

  def renew
    self.class.calls << [:renew, credential('refresh_token')]
    given(self.class.renewals.shift || raise('no renewal is left'))
  end

  private

  def given(result)
    result.is_a?(StandardError) ? raise(result) : result
  end
end

# The test marketplace on the list of platforms, offered beside Prom.
RSpec.shared_context 'with the test marketplace' do
  include_context 'with no marketplace calls counted'

  let(:test_market) { Inclamo::Marketplaces::TestAdapter }

  around { |example| with_modified_env(INCLAMO_MARKETPLACES: 'prom, test') { example.run } }

  before do
    stub_const('Inclamo::Marketplaces::ADAPTERS',
               Inclamo::Marketplaces::ADAPTERS.merge('test' => 'Inclamo::Marketplaces::TestAdapter'))
    test_market.reset!
  end

  # What a sign-in or a renewal of the test marketplace gives.
  def test_tokens(access, refresh = 'refresh-1', ends: 15.minutes.from_now, renewal_ends: 30.days.from_now)
    Inclamo::Marketplaces::Values::Tokens.new(credentials: { 'access_token' => access, 'refresh_token' => refresh }, expires_at: ends,
                                              renewal_expires_at: renewal_ends)
  end
end
