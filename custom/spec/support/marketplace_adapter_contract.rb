# frozen_string_literal: true

# What every adapter of a marketplace answers for, whatever the platform
# (Inclamo::Marketplaces::Adapter, capability marketplace-connection). The
# engine and the settings page rely on all of it.
#
# The spec that uses it describes the adapter's class and defines
#   connection            a connection of the platform with a key, not saved;
#   platform_answers(how) what the platform does with the next calls: :dialogs,
#                         :wrong_key, :no_right, :throttled, :broken, :silent
#                         or :nonsense.
RSpec.shared_examples 'a marketplace adapter' do
  let(:values) { Inclamo::Marketplaces::Values }
  let(:adapter) { Inclamo::Marketplaces.adapter(connection, purpose: :check) }

  def message_of(author)
    values::RemoteMessage.new(external_id: '1', author: author, text: 'Hello', label: nil, files: [], written_at: Time.current, edited_at: nil,
                              delivery: nil, reason: nil, subject: nil)
  end

  describe 'the platform' do
    it "is on the engine's list under its own key" do
      expect(described_class.key).to match(/\A[a-z]+\z/)
      expect(Inclamo::Marketplaces.adapter_class(described_class.key)).to eq(described_class)
      expect(adapter).to be_an_instance_of(described_class)
    end

    it 'has a name for people, a known side that writes, and a channel for the AI agent' do
      expect(described_class.title).to be_present
      expect(described_class::COUNTERPARTS).to include(described_class.counterpart)
      expect(described_class.channel(nil)).to match(/\A[a-z_]+\z/)
    end

    it 'describes its form: what is secret, and at most one date, the one the key ends' do
      fields = described_class.credential_fields

      expect(fields).to all(be_a(values::Field))
      expect(fields.map(&:name)).to all(be_a(String)).and(eq(fields.map(&:name).uniq))
      expect(fields.map(&:kind) - values::FIELD_KINDS).to be_empty
      dates = fields.select { |field| field.kind == :date }.map { |field| [field.name, field.secret] }
      expect(dates).to eq([['credential_expires_on', false]]).or(be_empty)
      expect(fields.any? { |field| field.secret && field.required }).to be(!described_class.oauth?)
    end

    it 'names what is read of a shop, each once and with an interval' do
      feeds = described_class.feeds(connection)

      expect(feeds).to be_present.and(all(be_a(values::Feed)))
      expect(feeds.map(&:key)).to eq(feeds.map(&:key).uniq)
      expect(feeds.map(&:seconds)).to all(be_positive)
      expect(described_class.requests_per_minute).to be_positive
    end

    it 'says what a reply may hold' do
      rules = described_class.rules

      expect(rules).to be_a(Inclamo::Marketplaces::Rules)
      expect(rules.text_limit).to be_positive
      expect(rules.replacements.keys - rules.forbidden).to be_empty
      expect(rules.file_size).to be_positive if rules.file_types.any?
      expect(rules.automatic_texts - Inclamo::Marketplaces::Rules::AUTOMATIC_TEXTS).to be_empty
    end

    it 'lets no notice open a conversation, and the shop always' do
      expect(described_class.opens_conversation?(message_of(:system))).to be(false)
      expect(described_class.opens_conversation?(message_of(:automatic))).to be(false)
      expect(described_class.opens_conversation?(message_of(:platform))).to be(described_class.counterpart != :buyer)
      expect(described_class.opens_conversation?(message_of(:shop))).to be(true) if described_class.author_roles?
    end

    it 'does not guess whose dialogs it sees' do
      expect(described_class.own_account([])).to be_nil
      expect(described_class.own_account(['', nil, 'a dialog of another form'])).to be_nil
      expect(described_class.foreign?('a dialog of another form', '101')).to be(false)
    end

    it 'answers the rest with a yes, a no or a number' do
      expect([described_class.oauth?, described_class.thread_ids_unique?, described_class.author_roles?]).to all(be(true).or(be(false)))
      expect(described_class.renew_ahead).to be >= 0
      expect(described_class.settle_after(:unknown) + described_class.settle_after(:waiting)).to all(be_positive)
    end
  end

  describe 'checking a key' do
    it 'tells whose key it is as far as the platform does, and leaves the connection alone' do
      platform_answers(:dialogs)
      before = connection.attributes

      identity = adapter.check

      expect(identity).to be_a(values::Identity)
      expect([identity.external_account_id, identity.name]).to all(be_nil.or(be_a(String)))
      expect(connection).to be_new_record.and(have_attributes(before))
    end

    {
      wrong_key: Inclamo::Marketplaces::Error::Unauthorized,
      no_right: Inclamo::Marketplaces::Error::Forbidden,
      throttled: Inclamo::Marketplaces::Error::Throttled,
      broken: Inclamo::Marketplaces::Error::Unavailable,
      silent: Inclamo::Marketplaces::Error::Timeout,
      nonsense: Inclamo::Marketplaces::Error::InvalidResponse
    }.each do |how, error|
      it "raises #{error.name.demodulize} for #{how.to_s.tr('_', ' ')}, without the key" do
        platform_answers(how)

        expect { adapter.check }.to raise_error(an_instance_of(error)) { |raised|
          connection.credentials.each_value { |secret| expect("#{raised.message} #{raised.inspect} #{raised.cause.inspect}").not_to include(secret) }
        }
      end
    end
  end
end
