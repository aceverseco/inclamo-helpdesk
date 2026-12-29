# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/epicentr_shop')

# Who of the people who write in a shop's dialogs is the shop's own, where the
# platform does not say it (capability epicentr-order-comments). Epicentr is the
# platform here; nothing of what is told is its own.
RSpec.describe Inclamo::Marketplaces::Authors do
  include_context 'with a shop on Epicentr'

  let(:authors) { described_class.new(shop.reload) }
  let(:colleague) { { userId: '8', firstName: 'Kim', lastName: 'Colleague' } }

  def writers(number = 1)
    described_class.new(shop.reload).in_dialog(dialog(number)).map { |one| [one.name, one.shop] }
  end

  def mark(text, shop_s, number = 1)
    message = lines(number).find { |one| one.content == text }
    authors.mark!(authors.of_message(message.id), shop_s)
  end

  before { comments_on(1, 'Is it ready?') }

  it 'takes everybody for the operator until something tells better' do
    comments_on(1, 'It is not', at: now + 1, **colleague)
    poll

    expect(shown).to eq([['incoming', 'Is it ready?'], ['incoming', 'It is not']])
    expect(writers).to eq([['Olena Operator', false], ['Kim Colleague', false]])
  end

  it 'counts as the shop everybody under whose name a reply of ours stands, in every dialog from then on' do
    poll
    leave(reply('Tomorrow'))
    comments_on(1, 'After noon', **token_owner)
    comments_on(2, 'We shall call', **token_owner)
    comments_on(2, 'When?', at: 1.second.from_now)

    poll

    expect(shown).to eq([['incoming', 'Is it ready?'], ['outgoing', 'Tomorrow'], ['outgoing', 'After noon']])
    expect(lines.last.content_attributes).to include('external_echo' => true, 'inclamo_written_on' => 'Epicentr',
                                                     'inclamo_author' => { 'id' => '7', 'name' => 'Sam Seller' })
    expect(shown(2)).to eq([['outgoing', 'We shall call'], ['incoming', 'When?']])
    expect(writers).to eq([['Olena Operator', false], ['Sam Seller', true]])
  end

  # The answer to the reply named nobody, so the page that shows it tells whose
  # name it stands under, and what else is his.
  { 'before' => -10, 'after' => 10 }.each do |place, seconds|
    it "knows them from one page with our reply and a comment of the same author #{place} it" do
      poll
      turns_of_epicentr << :silent
      message = leave(reply('Tomorrow'))
      comments_on(1, 'After noon', at: seconds.seconds.from_now, **token_owner)
      comments_on(1, 'Good', at: 20.seconds.from_now)

      poll

      told = [%w[outgoing Tomorrow], ['outgoing', 'After noon']]
      expect(shown).to eq([['incoming', 'Is it ready?'], *(seconds.positive? ? told : told.reverse), %w[incoming Good]])
      expect(message.reload).to have_attributes(status: 'sent', source_id: be_present)
    end
  end

  it 'finds a reply that was sent without an answer, and learns its author' do
    poll
    turns_of_epicentr << :lost
    message = settle(leave(reply('Tomorrow')))
    comments_on(1, 'After noon', **token_owner)

    poll

    expect(message).to be_sent
    expect(shown.last(2)).to eq([%w[outgoing Tomorrow], ['outgoing', 'After noon']])
  end

  describe 'an operator who writes the words of a reply of ours that did not arrive' do
    let(:petro) { { userId: '55', firstName: 'Petro', lastName: 'Operator' } }
    let(:not_there) { 'The reply is not in the dialog on Epicentr.' }
    let(:in_doubt) { 'We could not check whether Epicentr took the reply.' }

    # A short word everybody writes. `filed`: the shop is read before somebody looks
    # for the reply.
    def says_the_same(after: 5.seconds, filed: false, **who)
      turns_of_epicentr << :never
      message = leave(reply('Thanks'))
      comments_on(1, 'Thanks', at: after.from_now, **who)
      poll if filed
      settle(message)
    end

    # What he writes next, on an order of its own.
    def asks_for_a_refund(**who)
      comments_on(3, 'The buyer asks for a refund', **who)
      poll
      shown(3)
    end

    describe 'where it is known under whose name our replies stand' do
      before do
        comments_on(2, 'Good day', **petro)
        poll
        leave(reply('Tomorrow'))
      end

      { 'on this order' => {}, 'on another order alone' => { userId: '55', firstName: 'Petro', lastName: 'Operator' } }.each do |place, who|
        it "is no reply of ours, when he has written #{place}" do
          message = says_the_same(after: 30.seconds, **who)

          expect(asks_for_a_refund(**who)).to eq([['incoming', 'The buyer asks for a refund']])
          expect(message.reload).to have_attributes(status: 'failed', external_error: start_with(not_there))
          expect(shown.last).to eq(%w[incoming Thanks])
        end
      end

      it 'is not taken for one that Epicentr took and does not show yet' do
        turns_of_epicentr << :silent
        message = leave(reply('Thanks'))
        comments = epicentr_orders.find { |one| one[:id] == epicentr_id(1) }[:comments]
        ours = comments.pop
        comments_on(1, 'Thanks', at: 5.seconds.from_now, **petro)
        poll
        comments << ours
        poll

        expect(message.reload).to be_sent
        expect(shown.last(2)).to eq([%w[outgoing Thanks], %w[incoming Thanks]])
      end

      # Nothing but the name tells of him that he is not of the shop, also once this
      # comment is filed as the operator's.
      [false, true].each do |filed|
        it "is no reply of ours when he has not written before, and still may be one: #{filed ? 'filed' : 'not filed'} before the look" do
          message = says_the_same(filed: filed, **colleague)
          poll

          expect(message.reload).to have_attributes(status: 'failed', external_error: start_with(in_doubt))
          expect(shown.last).to eq(%w[incoming Thanks])
          expect(writers).to eq([['Olena Operator', false], ['Kim Colleague', false]])
        end
      end
    end

    describe 'where that is not known' do
      before do
        comments_on(2, 'Good day', **petro)
        poll
      end

      [{}, { userId: '55', firstName: 'Petro', lastName: 'Operator' }].each do |who|
        # Whoever made the token may have written in the cabinet before, and was taken
        # for the operator. So at the moment the reply left its words are likelier ours.
        it "is taken for it at that moment, and #{who.fetch(:firstName, 'Olena')} does not become the shop's by it" do
          message = says_the_same(**who)

          expect(asks_for_a_refund(**who)).to eq([['incoming', 'The buyer asks for a refund']])
          expect(message.reload).to have_attributes(status: 'sent', external_error: nil)
          expect(shown).to eq([['incoming', 'Is it ready?'], %w[outgoing Thanks]])
        end

        it "is not taken for it a minute later, when #{who.fetch(:firstName, 'Olena')} writes it" do
          message = says_the_same(after: 1.minute, **who)
          poll

          expect(message.reload).to have_attributes(status: 'failed', external_error: start_with(in_doubt))
          expect(shown).to eq([['incoming', 'Is it ready?'], %w[outgoing Thanks], %w[incoming Thanks]])
          expect(writers.pluck(1)).to all(be(false))
        end
      end

      it 'is not taken for it where nobody knows when it was written' do
        turns_of_epicentr << :never
        part = Inclamo::MarketplaceMessageKey.parts_of(leave(reply('Thanks')).id).sole
        dated = Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: 'one', author: :platform, author_id: '55', text: 'Thanks', label: nil,
                                                                 files: [], written_at: Time.current, edited_at: nil, delivery: nil, reason: nil,
                                                                 subject: nil)
        replies = Inclamo::Marketplaces::Sending::OwnReplies.new(dialog, Inclamo::Marketplaces.adapter_class('epicentr'))

        replies.read_back!([dated.with(undated: true)])
        expect(part.reload).to be_pending
        replies.read_back!([dated])
        expect(part.reload).to be_sent
      end
    end
  end

  # The name replies stand under is not known yet, but whose the other one is.
  it 'takes for the first reply of ours, of two with its words, the one of somebody who is not the operator' do
    poll
    comments_on(1, 'Yes', at: 10.seconds.ago)
    turns_of_epicentr << :lost

    message = settle(leave(reply('Yes')))
    comments_on(1, 'After noon', **token_owner)
    poll

    expect(message).to be_sent
    expect(shown).to eq([['incoming', 'Is it ready?'], %w[incoming Yes], %w[outgoing Yes], ['outgoing', 'After noon']])
  end

  # Kim has not written here before, so nothing but the name tells the two apart.
  it 'takes for a reply of ours, of two with its words, the one under the name those have' do
    poll
    leave(reply('Tomorrow'))
    comments_on(1, 'Thanks', at: 1.second.ago, **colleague)
    turns_of_epicentr << :lost

    message = settle(leave(reply('Thanks')))
    poll

    expect(message).to be_sent
    expect(shown.last(3)).to contain_exactly(%w[outgoing Tomorrow], %w[outgoing Thanks], %w[incoming Thanks])
    expect(writers).to eq([['Olena Operator', false], ['Kim Colleague', false]])
  end

  describe 'after another key was entered' do
    let(:lee) { { userId: '9', firstName: 'Lee', lastName: 'Admin' } }

    def enter_the_key_of_lee
      shop.reload.update!(key_entered_at: Time.current + 1, credentials: { 'token' => 'mp_another-token' })
      travel(1.minute)
      token_owner.replace(lee)
    end

    it 'learns the name again that replies have' do
      poll
      leave(reply('Tomorrow'))
      enter_the_key_of_lee
      turns_of_epicentr << :lost

      message = settle(leave(reply('Or the day after')))
      comments_on(1, 'One of us', **lee)
      comments_on(1, 'Me too', at: 1.second.from_now, userId: '7', firstName: 'Sam', lastName: 'Seller')
      poll

      expect(message).to be_sent
      expect(shown.last(2)).to eq([['outgoing', 'One of us'], ['outgoing', 'Me too']])
    end

    # The name replies had before says nothing of those with this key.
    it 'finds a reply under a name that wrote as the operator before' do
      comments_on(1, 'Leave it to me', at: now + 1, **lee)
      poll
      leave(reply('Tomorrow'))
      enter_the_key_of_lee
      turns_of_epicentr << :lost

      message = settle(leave(reply('Or the day after')))

      expect(message).to be_sent
      expect(shown.last).to eq(['outgoing', 'Or the day after'])
    end

    # What left with the key before is the shop's, but says nothing of the name
    # replies have now, whenever it is read back and however it is known.
    ['answered and read back before it', 'answered before it', 'answered after it', 'found after it without an answer'].each do |how|
      it "does not take the name of a reply of the key before for its own: #{how}" do
        comments_on(1, 'Leave it to me', at: now + 1, **lee)
        poll
        turns_of_epicentr << { 'answered after it' => -> { enter_the_key_of_lee }, 'found after it without an answer' => :lost }[how]
        earlier = leave(reply('Tomorrow'))
        poll if how.include?('read back')
        enter_the_key_of_lee unless token_owner == lee
        poll
        turns_of_epicentr << :lost

        message = settle(leave(reply('Or the day after')))
        comments_on(1, 'Me too', userId: '7', firstName: 'Sam', lastName: 'Seller')
        poll

        expect([earlier.reload, message]).to all(have_attributes(status: 'sent', external_error: nil))
        expect(shown.drop(2)).to eq([%w[outgoing Tomorrow], ['outgoing', 'Or the day after'], ['outgoing', 'Me too']])
      end
    end
  end

  describe 'what an administrator says' do
    before do
      connect_ai_agent(account, [shop.inbox])
      comments_on(1, 'Leave it to me', at: now + 1, **colleague)
      poll
    end

    it 'holds for the comments after it, in the whole shop, and not for those that are there' do
      expect(conversation).to be_pending

      mark('Leave it to me', true)
      comments_on(1, 'Done', **colleague)
      comments_on(2, 'Ready too', **colleague)
      comments_on(2, 'Good', at: 1.second.from_now)
      poll

      expect(shown).to eq([['incoming', 'Is it ready?'], ['incoming', 'Leave it to me'], %w[outgoing Done]])
      expect(conversation).to be_open
      expect(shown(2)).to eq([['outgoing', 'Ready too'], %w[incoming Good]])
      expect(writers).to eq([['Olena Operator', false], ['Kim Colleague', true]])
    end

    it 'can be taken back' do
      mark('Leave it to me', true)
      mark('Leave it to me', false)
      comments_on(1, 'Done', **colleague)
      poll

      expect(shown.last).to eq(%w[incoming Done])
      expect(conversation).to be_pending
    end

    it 'leaves nothing behind when it is taken back, so that a reply of ours still tells' do
      mark('Leave it to me', true)
      mark('Leave it to me', false)
      token_owner.replace(colleague)
      leave(reply('Tomorrow'))
      comments_on(1, 'It has left', **colleague)
      poll

      expect(shown.last(2)).to eq([%w[outgoing Tomorrow], ['outgoing', 'It has left']])
      expect(conversation).to be_open
      expect(writers).to eq([['Olena Operator', false], ['Kim Colleague', true]])
    end

    it 'tells of two comments with the words of a reply which one is ours' do
      mark('Leave it to me', true)
      token_owner.replace(colleague)
      comments_on(1, 'Thanks', at: 5.seconds.ago)
      turns_of_epicentr << :lost

      expect(settle(leave(reply('Thanks')))).to be_sent
      poll
      expect(shown.last(2)).to eq([%w[incoming Thanks], %w[outgoing Thanks]])
    end

    # Somebody at Epicentr may have made the token, and he may write there too.
    it 'counts more than the name our replies stand under' do
      leave(reply('Tomorrow'))
      comments_on(1, 'In the evening', **token_owner)
      poll
      mark('In the evening', false)
      leave(reply('Or later'))

      comments_on(1, 'I shall ask', **token_owner)
      poll

      expect(shown.last(2)).to eq([['outgoing', 'Or later'], ['incoming', 'I shall ask']])
    end

    it 'stops a reply of the AI agent after an answer of a marked colleague, and not after one of the operator' do
      bot = shop.inbox.agent_bot
      message = reply('It is ready', sender: bot)
      comments_on(1, 'Hello?')
      expect(leave(message)).to be_sent

      mark('Leave it to me', true)
      message = reply('It is ready since noon', sender: bot)
      comments_on(1, 'I have told them', **colleague)

      expect(leave(message)).to have_attributes(status: 'failed', external_error: start_with('The shop has already answered on Epicentr'))
      expect(written_on).to eq(['Is it ready?', 'Leave it to me', 'Hello?', 'It is ready', 'I have told them'])
      expect(conversation).to be_open
    end

    it 'keeps what is said by two people at one moment' do
      stale = [described_class.new(shop), described_class.new(Inclamo::MarketplaceConnection.find(shop.id))]
      stale.zip(%w[42 8]).each { |one, id| one.mark!(described_class::Author.new(id: id, name: nil), true) }

      expect(writers).to eq([['Olena Operator', true], ['Kim Colleague', true]])
    end
  end

  describe 'the author of a message' do
    it 'is told of one the platform has shown in a dialog of this shop, and of no other' do
      poll
      ours = leave(reply('Tomorrow'))
      incoming = lines.second
      other = shop_on_epicentr('mp_other-token')

      expect(authors.of_message(incoming.id)).to have_attributes(id: '42', name: 'Olena Operator')
      expect([ours.id, lines.first.id, 0, 'x', nil].map { |id| authors.of_message(id) }).to all(be_nil)
      expect(described_class.new(other).of_message(incoming.id)).to be_nil
    end

    it 'is nobody where the comment names none' do
      comments_on(3, 'Who am I?', userId: nil)
      poll

      expect(authors.of_message(lines(3).second.id)).to be_nil
      expect(writers(3)).to be_empty
    end
  end

  it 'has nothing to say where the platform tells whose side an author is on, or this version does not know it' do
    prom = create(:inclamo_marketplace_connection, :with_inbox)
    thread = create(:inclamo_marketplace_thread, connection: prom)
    message = Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: '1', author: :buyer, author_id: '7', text: 'Yes', label: nil, files: [],
                                                               written_at: now, edited_at: nil, delivery: nil, reason: nil, subject: nil)
    prom.update!(options: { described_class::OPTION => [{ 'id' => '7', 'marked' => true }] })

    %w[prom no-such-market].each do |platform|
      prom.update_columns(platform: platform) # rubocop:disable Rails/SkipsModelValidations
      told = described_class.new(prom)
      told.learn!(message.with(author_id: '9'), now)

      expect(told.told([message])).to eq([message])
      expect([told.in_dialog(thread), told.of_message(1)]).to all(be_nil)
      expect(prom.reload.options[described_class::OPTION].size).to eq(1)
    end
  end
end
