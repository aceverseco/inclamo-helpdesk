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
  # False where a message of the shop's opens no conversation there: the spec of
  # such a platform says so in the block it gives to `it_behaves_like`.
  let(:opened_by_the_shop) { true }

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
      expect(described_class.requests_per_minute).to be_nil.or(be_positive)
    end

    it 'has a list, a name and a channel for each site one key opens' do
      sites = described_class.several_sites

      expect(sites - described_class.feeds(connection).map(&:key)).to be_empty
      expect(sites.map { |site| described_class.title(site) }).to all(be_present).and(eq(sites.map { |site| described_class.title(site) }.uniq))
      channels = sites.map { |site| described_class.channel(site) }
      expect(channels).to all(match(/\A[a-z_]+\z/)).and(eq(channels.uniq))
    end

    it 'says what a reply may hold' do
      rules = described_class.rules

      expect(rules).to be_a(Inclamo::Marketplaces::Rules)
      expect(rules.text_limit).to be_positive
      expect(rules.replacements.keys - rules.forbidden).to be_empty
      expect(rules.file_size).to be_positive if rules.file_types.any?
      expect(rules.automatic_texts - Inclamo::Marketplaces::Rules::AUTOMATIC_TEXTS).to be_empty
    end

    it 'lets no notice open a conversation, the side that writes always, and the shop as the platform has it' do
      expect(described_class.opens_conversation?(message_of(:system))).to be(false)
      expect(described_class.opens_conversation?(message_of(:automatic))).to be(false)
      expect(described_class.opens_conversation?(message_of(:platform))).to be(described_class.counterpart != :buyer)
      expect(described_class.opens_conversation?(message_of(:buyer))).to be(true) if described_class.counterpart == :buyer
      expect(described_class.opens_conversation?(message_of(:shop))).to be(opened_by_the_shop) if described_class.author_roles?
    end

    it 'does not guess whose dialogs it sees' do
      expect(described_class.own_account([])).to be_nil
      expect(described_class.own_account(['', nil, 'a dialog of another form'])).to be_nil
      expect(described_class.foreign?('a dialog of another form', '101')).to be_falsey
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
#   feed                     the list that is read, where it is not the first;
#   page_size                how many messages make sure to fill several pages;
#   told_at                  the times a first reading gives two dialogs, where
#                            they are not those of their last messages.
RSpec.shared_examples 'a marketplace adapter that reads' do
  include_context 'with no marketplace calls counted'

  let(:values) { Inclamo::Marketplaces::Values }
  let(:feed) { described_class.feeds(connection).first }
  let(:now) { Time.current.floor }

  let(:told_at) { contain_exactly(now - 60, now - 30).or(all(be_nil)) }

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
    expect(shown.map(&:last_message_at)).to told_at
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

# What the engine relies on when it sends a reply (Inclamo::Marketplaces::Sending).
#
# The spec that uses it defines, besides `connection`:
#   dialog                 a dialog of the connection (Inclamo::MarketplaceThread);
#   platform_takes(how)    what the platform does with the next messages: it takes
#                          them (:message), or answers :wrong_key, :no_right,
#                          :throttled, :refused, :broken, :nonsense, or nothing
#                          (:silent);
#   asked                  how many times it was asked to take one;
#   shown(unit)            the RemoteMessage it shows for a unit it took, as the
#                          adapter reads it.
RSpec.shared_examples 'a marketplace adapter that sends' do
  include_context 'with no marketplace calls counted'

  let(:values) { Inclamo::Marketplaces::Values }
  let(:rules) { described_class.rules }
  let(:sender) { Inclamo::Marketplaces.adapter(connection, purpose: :reply) }
  let(:text) { "Good day.\nThe size 42 is in stock, and we can send it today." }

  def reply_with(text, *types)
    files = types.each_with_index.map do |type, n|
      values::ReplyFile.new(name: "file #{n}", content_type: type, size: 100 + n, url: "https://files.example/#{n}",
                            opener: ->(&block) { block.call(StringIO.new('x' * (100 + n))) })
    end
    values::Reply.new(text: text, files: files)
  end

  # Within the rules, with a file where the platform takes one.
  def whole_reply
    reply_with(text, *(rules.takes_files? ? rules.file_types.first(1) : []))
  end

  it 'can send' do
    expect(described_class.replies_not_built?).to be(false)
    expect(described_class.reopens?).to be(true).or(be(false))
  end

  it 'cuts a reply into units that lose nothing, in the same way each time, without the network' do
    long = rules.split ? Array.new(rules.text_limit / 8) { |n| "Sentence #{n}." }.join(' ') : text
    units = sender.plan(reply_with(long))

    expect(units).to all(be_a(values::Unit))
    expect(units.map(&:kind) - values::UNIT_KINDS).to be_empty
    expect(units.map { |unit| Inclamo::Marketplaces::Text.length(unit.text) }).to all(be_between(1, rules.text_limit))
    expect(units.map(&:text).join(' ').split).to eq(long.split)
    expect(sender.plan(reply_with(long))).to eq(units)
    expect(asked).to eq(0)
  end

  it 'puts each file into one unit, and none before the text' do
    skip 'the platform takes no files' unless rules.takes_files?

    types = Array.new(rules.files_per_reply || 3) { |n| rules.file_types[n % rules.file_types.size] }
    reply = reply_with(text, *types)
    units = sender.plan(reply)

    expect(units.flat_map(&:files)).to match_array(reply.files)
    expect(units.first.text).to be_present
    expect(sender.plan(reply_with('', types.first)).flat_map(&:files).size).to eq(1) unless rules.files_need_text
  end

  it 'delivers each unit by one request and says what the platform made of it' do
    platform_takes(:message)

    sender.plan(whole_reply).each.with_index(1) do |unit, n|
      delivery = sender.deliver(dialog, unit)

      expect(delivery).to be_a(values::Delivery)
      expect(values::DELIVERY_STATES).to include(delivery.state)
      expect(delivery.external_id).to be_nil.or(be_a(String).and(be_present))
      expect(asked).to eq(n)
    end
  end

  it 'knows each unit again when it is read back, and no other message' do
    units = sender.plan(whole_reply)
    prints = units.map { |unit| sender.fingerprint(unit) }

    expect(prints).to all(be_present).and(eq(prints.uniq))
    expect(units.map { |unit| sender.fingerprint(shown(unit)) }).to eq(prints)
    expect(sender.fingerprint(shown(units.first).with(text: 'Something else', files: []))).not_to eq(prints.first)
    expect(sender.fingerprint(shown(units.first).with(text: nil, files: []))).to be_nil
  end

  # Whether a reply may be sent again hangs on this.
  {
    wrong_key: ['Unauthorized', false], no_right: ['Forbidden', false], throttled: ['Throttled', false], refused: ['Refused', false],
    broken: ['Unavailable', true], silent: ['Timeout', true], nonsense: ['InvalidResponse', true]
  }.each do |how, (name, unknown)|
    it "says after #{how.to_s.tr('_', ' ')} that the message #{unknown ? 'may have' : 'has not'} arrived, without its words or the key" do
      platform_takes(how)

      sender.plan(whole_reply).each do |unit|
        expect { sender.deliver(dialog, unit) }.to raise_error(an_instance_of(Inclamo::Marketplaces::Error.const_get(name))) { |raised|
          expect(raised.outcome_unknown?).to be(unknown)
          expect("#{raised.message} #{raised.inspect} #{raised.cause.inspect}").not_to include(text, *connection.credentials.values)
        }
      end
    end
  end

  it 'counts every message among the calls of the minute, and asks nothing beyond them' do
    allow(described_class).to receive(:requests_per_minute).and_return(0)

    expect { sender.deliver(dialog, sender.plan(reply_with(text)).first) }.to raise_error(Inclamo::Marketplaces::Error::OverBudget)
    expect(asked).to eq(0)
  end
end
