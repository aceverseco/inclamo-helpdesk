# frozen_string_literal: true

require Rails.root.join('custom/spec/support/marketplace_calls')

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

# What the engine relies on when it reads a shop (Inclamo::Marketplaces::Poll).
#
# The spec that uses it defines, besides `connection` and `platform_answers`:
#   platform_holds(messages) what is written there: [{ dialog:, text:, at: }], in
#                            the order it came; `dialog` is any word, and each
#                            is another buyer's dialog. All of it, each time;
#   dialog_id(word)          the dialog's name on the platform;
#   page_size                how many messages make sure to fill several pages.
RSpec.shared_examples 'a marketplace adapter that reads' do
  include_context 'with no marketplace calls counted'

  let(:values) { Inclamo::Marketplaces::Values }
  let(:feed) { described_class.feeds(connection).first }
  let(:now) { Time.current.floor }

  before { connection.started_at = 1.hour.ago }

  def reading_adapter
    Inclamo::Marketplaces.adapter(connection, purpose: :poll)
  end

  # Every page from a cursor on: [the dialogs shown, the last cursor].
  def pages(cursor = nil)
    shown = []
    50.times do
      page = reading_adapter.list(feed, cursor: cursor)
      expect(page).to be_a(values::Page)
      expect(page.cursor).to be_a(String)
      expect(page.threads).to all(be_a(values::ThreadSummary))
      shown.concat(page.threads)
      return [shown, page.cursor] if page.complete

      cursor = page.cursor
    end
    raise 'the list has no end'
  end

  def row(summary)
    build(:inclamo_marketplace_thread, connection: connection, site: summary.site, kind: summary.kind, external_id: summary.external_id)
  end

  def written(count, dialog: 'a', from: now - 30.minutes)
    Array.new(count) { |n| { dialog: dialog, text: "Text #{n}", at: from + n } }
  end

  it 'names a dialog so that the engine can keep it and ask for it again' do
    platform_holds([{ dialog: 'a', text: 'Good day', at: now - 60 }, { dialog: 'b', text: 'Hello', at: now - 30 }])

    shown, = pages

    expect(shown.map(&:external_id)).to contain_exactly(dialog_id('a'), dialog_id('b'))
    expect(shown.map(&:kind) - values::THREAD_KINDS).to be_empty
    expect(shown.map(&:marker)).to all(be_a(String).and(be_present))
    expect(shown.map(&:site)).to all(be_a(String).or(be_nil))
    expect(shown.map(&:last_message_at)).to contain_exactly(now - 60, now - 30).or(all(be_nil))
    expect(shown.filter_map(&:buyer)).to all(have_attributes(key: be_present))
  end

  it 'gives the messages oldest first, each with an id, an author and a time' do
    platform_holds([{ dialog: 'a', text: 'First', at: now - 60 }, { dialog: 'a', text: 'Second', at: now - 30 }])
    summary = pages.first.last

    [summary.messages, reading_adapter.read(row(summary), since: now - 10.minutes).messages].compact.each do |messages|
      expect(messages.map(&:text)).to eq(%w[First Second])
      expect(messages.map(&:external_id)).to all(be_a(String)).and(eq(messages.map(&:external_id).uniq))
      expect(messages.map(&:written_at)).to eq([now - 60, now - 30])
      expect(messages.map(&:author) - values::AUTHORS).to be_empty
    end
  end

  it 'gives of one dialog what was written since a time, that second included, and nothing of another' do
    platform_holds([{ dialog: 'a', text: 'Before', at: now - 61 }, { dialog: 'a', text: 'Then', at: now - 60 },
                    { dialog: 'b', text: 'Of another', at: now - 50 }, { dialog: 'a', text: 'After', at: now - 40 }])
    thread = row(pages.first.find { |summary| summary.external_id == dialog_id('a') })

    reading = reading_adapter.read(thread, since: now - 60)

    expect(reading.messages.map(&:text)).to eq(%w[Then After])
    expect(reading.closed).to be(true).or(be(false))
  end

  it 'gives a dialog of many messages whole' do
    platform_holds(written(page_size))

    messages = reading_adapter.read(row(pages.first.last), since: now - 40.minutes).messages

    expect(messages.map(&:text)).to eq(written(page_size).pluck(:text))
  end

  it 'shows every dialog with something new over all pages, and goes on from a cursor' do
    many = Array.new(page_size) { |n| { dialog: "d#{n}", text: 'Good day', at: now - 30.minutes + (n / 3) } }
    platform_holds(many)
    shown, cursor = pages
    expect(shown.map(&:external_id).uniq).to match_array(many.map { |one| dialog_id(one[:dialog]) })

    platform_holds(many + [{ dialog: 'late', text: 'Hello', at: now }])
    expect(pages(cursor).first.map(&:external_id)).to include(dialog_id('late'))
  end

  it 'changes the marker with a new message, and only then' do
    marker = ->(shown) { shown.reverse.find { |summary| summary.external_id == dialog_id('a') }&.marker }
    old = [{ dialog: 'a', text: 'First', at: now - 60 }]
    platform_holds(old)
    shown, cursor = pages
    first = marker.call(shown)

    expect([nil, first]).to include(marker.call(pages(cursor).first))
    platform_holds(old + [{ dialog: 'a', text: 'Second', at: now - 60 }])
    expect(marker.call(pages(cursor).first)).to be_present.and(satisfy { |second| second != first })
  end

  it 'counts every call among those of the minute' do
    platform_holds([{ dialog: 'a', text: 'Good day', at: now - 60 }])
    allow(described_class).to receive(:requests_per_minute).and_return(0)

    expect { reading_adapter.list(feed, cursor: nil) }.to raise_error(Inclamo::Marketplaces::Error::OverBudget)
    expect { reading_adapter.read(build(:inclamo_marketplace_thread, connection: connection, site: feed.key), since: now) }
      .to raise_error(Inclamo::Marketplaces::Error::OverBudget)
  end

  %i[wrong_key no_right throttled broken silent nonsense].each do |how|
    it "raises the same errors as for a key when the platform answers #{how.to_s.tr('_', ' ')}, without the key" do
      platform_answers(how)
      expected = { wrong_key: 'Unauthorized', no_right: 'Forbidden', throttled: 'Throttled', broken: 'Unavailable', silent: 'Timeout',
                   nonsense: 'InvalidResponse' }.fetch(how)
      thread = build(:inclamo_marketplace_thread, connection: connection, site: feed.key, external_id: dialog_id('a'))

      [-> { reading_adapter.list(feed, cursor: nil) }, -> { reading_adapter.read(thread, since: now) }].each do |call|
        expect(&call).to raise_error(an_instance_of(Inclamo::Marketplaces::Error.const_get(expected))) { |raised|
          connection.credentials.each_value { |secret| expect("#{raised.message} #{raised.inspect} #{raised.cause.inspect}").not_to include(secret) }
        }
      end
    end
  end
end
