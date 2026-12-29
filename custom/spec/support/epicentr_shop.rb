# frozen_string_literal: true

require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')
require Rails.root.join('custom/spec/support/epicentr_orders')

# A shop on Epicentr that is connected, with the comments of its orders read,
# filed and answered as they are in use; Epicentr's answers are stubbed
# (EpicentrOrders). Every person, number, text and token is made up.
RSpec.shared_context 'with a shop on Epicentr' do
  include_context 'with no marketplace calls counted'
  include_context 'with each listener told once'
  include ActiveJob::TestHelper
  include AiServiceStubs
  include EpicentrOrders

  let(:now) { Time.utc(2026, 12, 28, 12, 0, 0) }
  let(:account) { create(:account) }
  let(:shop) { shop_on_epicentr('mp_token-for-specs', account: account) }
  # Under whose name Epicentr shows what is sent with the token.
  let(:token_owner) { { userId: '7', firstName: 'Sam', lastName: 'Seller' } }
  # What becomes of the next replies, in turn: nil when nothing is special;
  # :silent, made and not shown in the answer; :lost, made and never answered;
  # :never, neither made nor answered. Or what happens before the answer comes.
  let(:turns_of_epicentr) { [] }

  before do
    travel_to(now)
    stub_epicentr
    stub_epicentr_replies
    shop
  end

  def shop_on_epicentr(token, connected_at: now - 1.day, **)
    create(:inclamo_marketplace_connection, :with_inbox, :with_feeds, platform: 'epicentr', credentials: { 'token' => token },
                                                                      started_at: connected_at, connected_at: connected_at, **)
  end

  def stub_epicentr_replies
    stub_request(:post, %r{\A#{EpicentrOrders::HOST}/v3/orders/[^/]+/comments\z}o).to_return do |request|
      order = epicentr_orders.find { |one| request.uri.path.include?(one[:id]) }
      next { status: 404, body: { code: 404, message: 'entity.not_found' }.to_json } unless order

      turn = turns_of_epicentr.shift
      comment = epicentr_comment(JSON.parse(request.body)['content'], Time.current, **token_owner)
      order[:comments] << comment unless turn == :never
      raise Errno::ECONNRESET if %i[lost never].include?(turn)

      turn.call if turn.respond_to?(:call)

      turn == :silent ? { status: 204, body: '' } : { status: 201, body: comment.to_json }
    end
  end

  # Somebody comments on an order at Epicentr; the operator, where nobody is named.
  def comments_on(number, text, at: Time.current, **who)
    order = epicentr_orders.find { |one| one[:id] == epicentr_id(number) }
    epicentr_orders << (order = epicentr_order(number, now - 2.hours)) unless order
    order[:comments] << epicentr_comment(text, at, **who)
  end

  # The next reading, as the job makes it.
  def poll(connection = shop, after: 5.minutes)
    travel(after)
    Inclamo::Marketplaces::Poll.call(connection.id, connection.feeds.ids, Time.current)
    connection.reload
  end

  def dialog(number = 1)
    shop.threads.find_by(external_id: epicentr_id(number))
  end

  def conversation(number = 1)
    dialog(number)&.conversation
  end

  def lines(number = 1)
    Message.unscoped.where(conversation_id: conversation(number).id).order(:created_at, :id).to_a
  end

  # [type, text] of what the conversation of an order shows below its first line.
  def shown(number = 1)
    lines(number).drop(1).map { |message| [message.message_type, message.content] }
  end

  # A reply as Chatwoot stores it; nothing leaves until `leave`.
  def reply(text, number = 1, sender: create(:user, account: account))
    create(:message, account: account, inbox: shop.inbox, conversation: conversation(number), message_type: :outgoing, content: text, sender: sender)
  end

  def leave(message)
    perform_enqueued_jobs(only: EventDispatcherJob) { SendReplyJob.perform_now(message.id) }
    message.reload
  end

  # The looks that are due for a reply nobody answered for, each at its time.
  def settle(message)
    while (at = dialog.message_keys.where.not(kind: 'promised').minimum(:check_at))
      travel_to(at.future? ? at : 30.seconds.from_now)
      Inclamo::Marketplaces::Settle.call(dialog.id)
    end
    message.reload
  end

  # What stands on an order at Epicentr.
  def written_on(number = 1)
    epicentr_orders.find { |one| one[:id] == epicentr_id(number) }[:comments].pluck(:content)
  end
end
