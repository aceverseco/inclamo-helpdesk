# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/olx_account')

# A reply on its way to a chat of OLX (capability olx-chat): a text in every
# message, files by their addresses, and the wait while OLX shuts us out.
RSpec.describe Inclamo::Marketplaces::SendService do
  include_context 'with a connected OLX account'
  include AiServiceStubs

  let(:conversation) { chat('chat-a').conversation }
  let(:bot) { AgentBot.find(connect_ai_agent(account, [connection.inbox]).agent_bot_id) }

  before do
    poll
    olx_chat('chat-a', olx_message('1', now + 30, 'Is it for sale?'))
    poll_after
    travel(10.seconds)
    olx_asked.clear
  end

  def failed(message, words)
    expect(leave(message)).to have_attributes(status: 'failed', external_error: words, source_id: nil)
  end

  describe 'a text with files' do
    it 'is one message at OLX, and one here' do
      message = leave(reply('Both sides of it', conversation, files: %w[front.png back.png]))

      name, text, addresses = olx_sent.sole
      expect([name, text]).to eq(['chat-a', 'Both sides of it'])
      expect(addresses.map { |url| url[%r{/rails/active_storage/blobs/proxy/[^/]+/(.+)\z}, 1] }).to eq(%w[front.png back.png])
      expect(message).to have_attributes(status: 'sent', source_id: 'sent-1', external_error: nil)
      poll_after
      expect(texts(conversation)).to eq(['Is it for sale?', 'Both sides of it'])
    end

    it 'has its files with the last part of a long text' do
      words = Array.new(900) { |n| "word#{n}" }

      message = leave(reply(words.join(' '), conversation, files: %w[front.png]))

      expect(olx_sent.map { |one| one.last.size }).to eq([0, 1])
      expect(olx_sent.flat_map { |one| one.second.split }).to eq(words)
      expect(message).to have_attributes(status: 'sent', source_id: 'sent-2')
      poll_after
      expect(conversation.messages.count).to eq(2)
    end

    it 'does not leave without a text, with a tenth file, or with a file of another kind' do
      failed(reply('', conversation, files: %w[front.png]), 'OLX takes a file only together with a text. Add a few words and send it again.')
      failed(reply('Ten', conversation, files: Array.new(10) { |n| "#{n}.png" }), 'Files in one reply on OLX: 9 at most. Nothing was sent.')
      document = reply('The papers', conversation, files: %w[act.png])
      document.attachments.sole.file.attach(io: StringIO.new("%PDF-1.4\n"), filename: 'act.pdf', content_type: 'application/pdf')
      failed(document, 'OLX does not take the file "act.pdf": only JPG, PNG up to 10 MB. Nothing was sent.')

      expect([olx_sent, olx_asked]).to eq([[], []])
    end

    # Whoever has the address of a file has the file.
    it 'has the addresses of its files in no line of the log, in no row and in no job' do
      lines = StringIO.new
      logger = ActiveSupport::Logger.new(lines, level: :debug)
      [Rails, ActiveRecord::Base, ActiveJob::Base].each { |one| allow(one).to receive(:logger).and_return(logger) }
      message = reply('My words', conversation, files: %w[front.png])
      lines.truncate(0)

      leave(message)
      olx_answers['POST /threads/chat-a/messages'] = { status: 502, body: '' }
      leave(reply('My other words', conversation, files: %w[back.png]))

      expect(olx_sent.sole.last.sole).to be_present
      expect(lines.string).to include('olx did not take message').and(satisfy { |said| said.exclude?('/proxy/') })
      expect(lines.string.lines.grep(/\[inclamo\]/).join).not_to match(/words|front|back/)
      expect(chat('chat-a').message_keys.sent.pluck(:external_id, :reason)).to eq([['sent-1', nil]])
      expect(enqueued_jobs.to_json).not_to include('/proxy/')
    end
  end

  describe 'an answer of OLX that names no message' do
    before { olx_ways[:named] = false }

    it 'leaves the reply known by its text: it is not filed a second time' do
      message = leave(reply('It is still for sale', conversation))
      expect(message).to have_attributes(status: 'sent', source_id: nil)

      2.times { poll_after }

      expect(message.reload).to have_attributes(status: 'sent', source_id: 'sent-1')
      expect(texts(conversation)).to eq(['Is it for sale?', 'It is still for sale'])
    end

    it 'leaves the conversation with the AI agent' do
      bot
      conversation.update!(status: :pending)
      message = leave(reply('It is still for sale', conversation, sender: bot))

      2.times { poll_after }

      expect(message.reload).to have_attributes(status: 'sent', source_id: 'sent-1')
      expect(conversation.reload).to be_pending
      expect(texts(conversation)).to eq(['Is it for sale?', 'It is still for sale'])
    end
  end

  it 'has the chat read before a reply of the AI agent leaves, which stops for an answer from the app' do
    bot
    conversation.update!(status: :pending)
    olx_chats.sole[:messages] << olx_message('2', Time.current - 5, 'It is sold', type: 'sent')

    failed(reply('It is still for sale', conversation, sender: bot), start_with('The shop has already answered on OLX'))

    expect(olx_sent).to be_empty
    expect(olx_calls).to eq('/threads/:id' => 1, '/threads/:id/messages' => 1)
    expect(conversation.reload).to be_open
  end

  # Its numbers a moment ahead of its messages: asked for the rest, it has none.
  describe 'while OLX counts a message it does not show yet' do
    it 'does not say of a reply without an answer that it is not there, and finds it later' do
      olx_answers['POST /threads/chat-a/messages'] = { status: 502, body: '' }
      message = leave(reply('It is still for sale', conversation))
      olx_answers.clear
      olx_chats.sole.update(total: 2, unread: 1)

      [15, 45, 120, 1].each do |seconds|
        travel(seconds)
        Inclamo::Marketplaces::Settle.call(chat('chat-a').id)
      end
      expect(message.reload).to be_failed.and(have_attributes(external_error: start_with('We could not check')))

      olx_chats.sole[:messages] << olx_message('ours', message.created_at + 1, 'It is still for sale', type: 'sent')
      2.times { poll_after }
      expect(message.reload).to have_attributes(status: 'sent', source_id: 'ours', external_error: nil)
      expect(texts(conversation)).to eq(['Is it for sale?', 'It is still for sale'])
    end

    it 'sends no reply of the AI agent: somebody may have answered in the app' do
      bot
      conversation.update!(status: :pending)
      olx_chats.sole.update(total: 2, unread: 0)

      failed(reply('It is still for sale', conversation, sender: bot), start_with('We could not read the dialog on OLX'))

      expect(olx_sent).to be_empty
      expect(conversation.reload).to be_open
    end
  end

  it 'says why OLX refused it, in the words of OLX in either form' do
    fault = { status: 400, title: 'Invalid request', validation: [{ field: 'text', detail: 'This value is not allowed.' }] }
    [{ error: fault }, { data: { error: fault } }].each do |body|
      olx_answers_for('POST /threads/chat-a/messages', status: 400, body: body)

      failed(reply('A word', conversation), 'OLX refused the reply: This value is not allowed')
    end
  end

  it 'says so where OLX forbids it to the account' do
    olx_answers_for('POST /threads/chat-a/messages', status: 403)

    failed(reply('A word', conversation), start_with('OLX does not let this shop send messages.'))
    expect(connection.reload).to be_connected.and(have_attributes(shut_out_until: nil))
  end

  describe 'while OLX shuts our address out' do
    let(:until_then) { 'OLX takes no requests from this server until 10:32 UTC. The reply was not sent. Send it again after that.' }

    # At 10:01:10, by a reading: for half an hour.
    before do
      olx_answers_for('/threads', status: 403, body: OlxChats::BLOCK_PAGE)
      poll
      olx_answers.clear
      olx_asked.clear
    end

    it 'says until when, asks nothing, and leaves by Retry after that and not by itself' do
      message = reply('It is still for sale', conversation)
      failed(message, until_then)
      travel(20.minutes)
      failed(reply('And in blue', conversation), until_then)

      travel_to(now + 32.minutes)
      poll
      expect(message.reload).to be_failed
      expect(olx_sent).to be_empty

      message.with_lock { Messages::StatusUpdateService.new(message, 'sent').perform }
      expect(leave(message)).to have_attributes(status: 'sent', external_error: nil, source_id: 'sent-1')
      expect(olx_sent.map(&:second)).to eq(['It is still for sale'])
    end

    it 'says the same of a reply of the AI agent, whose conversation is then the team\'s' do
      bot
      conversation.update!(status: :pending)

      failed(reply('It is still for sale', conversation, sender: bot), until_then)

      expect(olx_asked).to be_empty
      expect(conversation.reload).to be_open
      expect(connection.reload).to be_connected
    end

    it 'asks for no new access for the sake of a reply' do
      renewed = olx_gives_access
      connection.update!(credential_expires_at: 1.minute.ago)

      failed(reply('It is still for sale', conversation), until_then)

      expect(renewed).not_to have_been_requested
      expect(connection.reload).to be_connected
    end
  end

  it 'has the time by the clock of the inbox, or else of the account, and in its language' do
    account.update!(locale: 'uk', custom_attributes: { 'timezone' => 'Europe/Kyiv' })
    olx_answers_for('POST /threads/chat-a/messages', status: 403, body: OlxChats::BLOCK_PAGE)

    failed(reply('Так', conversation),
           'До 12:32 OLX не приймає запити з цього сервера. Відповідь не надіслано. Надішліть її ще раз після цього часу.')
    account.update!(reporting_timezone: 'Europe/London')
    failed(reply('Так', conversation), start_with('До 10:32 OLX'))
    connection.inbox.update!(timezone: 'Europe/Warsaw')
    failed(reply('Так', conversation), start_with('До 11:32 OLX'))
  end

  it 'renews an access that has run out once, for the reply and for the reading' do
    connection.update!(credential_expires_at: 1.minute.ago)
    renewed = olx_gives_access
    olx_chats.sole[:messages] << olx_message('2', Time.current, 'Hello?')

    expect(leave(reply('It is', conversation))).to have_attributes(status: 'sent', source_id: 'sent-1')
    poll_after

    expect(renewed).to have_been_requested.once
    expect(texts(conversation)).to contain_exactly('Is it for sale?', 'Hello?', 'It is')
  end
end
