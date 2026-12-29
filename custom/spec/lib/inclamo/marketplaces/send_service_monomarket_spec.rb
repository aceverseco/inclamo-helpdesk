# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/monomarket_shop')

# A reply on its way to a support request of monomarket (capability
# monomarket-support): what keeps it back, and in which words.
RSpec.describe Inclamo::Marketplaces::SendService do
  include_context 'with a connected shop on monomarket'
  include AiServiceStubs

  let(:closed) do
    { en: 'This request is closed. It can be reopened only in the monomarket cabinet, within 14 days.',
      uk: 'Звернення закрите. Відкрити його знову можна лише в кабінеті monoмаркету, протягом 14 днів.' }
  end
  let(:photo) { Rails.root.join('spec/assets/avatar.png').binread }
  let(:pdf) { "%PDF-1.4\n1 0 obj\nendobj\n" }

  before do
    tickets << ticket('1', messages: [message(1, now - 50)])
    poll
    asked.clear
  end

  # The texts monomarket got.
  def sent
    asked.select { |one| one[:call] == :send }.map { |one| text_of(one[:body]) }
  end

  def failure_of(message)
    leave(message)
    expect(message).to have_attributes(status: 'failed', source_id: nil)
    message.external_error
  end

  describe 'a closed request' do
    it 'takes no reply, whether we know it already or not, and the reason names the cabinet and the 14 days' do
      closed.each do |language, words|
        account.update!(locale: language)
        tickets.sole[:status] = 'OPEN'
        poll_after
        tickets.sole[:status] = 'CLOSED'

        expect(connection.threads.sole.closed).to be(false)
        expect(failure_of(reply('A moment too late'))).to eq(words)
        poll_after
        expect(connection.threads.sole.closed).to be(true)
        expect(failure_of(reply('Much too late'))).to eq(words)
      end
      # Only the one we did not know of was tried.
      expect(sent).to eq(['A moment too late'] * 2)
    end

    it 'gets the reply once it is open again, also before the list says so' do
      tickets.sole[:status] = 'CLOSED'
      poll_after
      tickets.sole[:status] = 'OPEN'

      expect(leave(reply('Thank you for looking again'))).to have_attributes(status: 'sent', source_id: 'sent-1', external_error: nil)
      expect(sent).to eq(['Thank you for looking again'])
    end

    it 'that closes between two parts of a reply says how much of it arrived' do
      account.update!(locale: 'uk')
      next_answers[:send].push(nil, problem(409))

      message = leave(reply('a' * 1500))

      partly = 'Надіслано 1 з 2 частин. Повторне надсилання надішле решту.'
      expect(message).to have_attributes(status: 'failed', external_error: "#{closed[:uk]} #{partly}")
    end
  end

  describe 'the files of a reply' do
    it 'leave with its text in one message' do
      message = leave(reply('The act and a photo', files: { 'act.pdf' => pdf, 'lamp.png' => photo }))

      expect(message).to have_attributes(status: 'sent', source_id: 'sent-1')
      expect(sent).to eq(['The act and a photo'])
      expect(asked.last[:body].scan(/name="files"; filename="([^"]+)"/n).flatten).to eq(%w[act.pdf lamp.png])
    end

    it 'need a text, and the reason says so in the language of the account' do
      { en: 'monomarket needs a text beside a file. Nothing was sent.',
        uk: 'monoмаркет приймає файл лише разом із текстом. Нічого не надіслано.' }.each do |language, words|
        account.update!(locale: language)
        expect(failure_of(reply(nil, files: { 'lamp.png' => photo }))).to eq(words)
      end
      expect(asked).to be_empty
    end

    it 'go with the first part of a long text, so that nothing of it leaves when monomarket refuses them' do
      long = reply('a' * 2500, files: { 'lamp.png' => photo })
      next_answers[:send] << problem(422, 'Файл не пройшов перевірку.')

      expect(failure_of(long)).to eq('monomarket refused the reply: Файл не пройшов перевірку')
      expect(calls).to eq([:send])
      expect(tickets.sole[:messages].size).to eq(1)

      asked.clear
      press_retry(long)
      expect(leave(long)).to have_attributes(status: 'sent', source_id: 'sent-3')
      expect(asked.map { |one| one[:headers]['Content-Type'][%r{\A[a-z]+/[a-z-]+}] }).to eq(%w[multipart/form-data application/json application/json])
    end

    it 'keep the whole reply back when one of them does not pass, however long its text is' do
      long = 'a' * 2500
      video = "\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom".b
      eleven = Array.new(11) { |n| ["photo-#{n}.png", photo] }.to_h

      expect(failure_of(reply(long, files: { 'lamp.png' => photo, 'lamp.mp4' => video })))
        .to eq('monomarket does not take the file "lamp.mp4": only PNG, JPG, WEBP, PDF up to 5 MB. Nothing was sent.')
      expect(failure_of(reply(long, files: { 'act.pdf' => pdf.ljust(5.megabytes + 1, ' ') })))
        .to eq('The file "act.pdf" is too large: monomarket takes PNG, JPG, WEBP, PDF up to 5 MB. Nothing was sent.')
      expect(failure_of(reply(long, files: eleven))).to eq('Files in one reply on monomarket: 10 at most. Nothing was sent.')
      expect(asked).to be_empty
    end

    it 'that our storage cannot give whole keep the reply back at once, and monomarket is asked nothing' do
      message = reply('The act', files: { 'act.pdf' => pdf })
      message.attachments.sole.file.blob.update!(checksum: Digest::MD5.base64digest('another'))

      2.times do
        expect(failure_of(message)).to eq('A file of this reply could not be read. Nothing was sent. Attach it again.')
        press_retry(message)
      end
      expect(asked).to be_empty
    end

    it 'of the largest size leave, ten of them' do
      ten = Array.new(10) { |n| ["act-#{n}.pdf", pdf] }.to_h.merge('act-0.pdf' => pdf.ljust(5.megabytes, ' '))

      expect(leave(reply('Ten acts', files: ten)).status).to eq('sent')
    end
  end

  it 'sends a long text in three messages in its order, and shows one, which is not read back as another' do
    text = Array.new(25) { |n| "Sentence #{n.to_s.rjust(2, '0')} #{'x' * 87}." }.join(' ')
    message = leave(reply(text))

    expect(sent.size).to eq(3)
    expect(sent.map(&:size)).to all(be <= 1000)
    expect(sent.join(' ')).to eq(text)
    expect(message).to have_attributes(status: 'sent', source_id: 'sent-3')
    poll_after
    expect(conversation.messages.outgoing.sole.content).to eq(text)
  end

  # monomarket does not promise the time of a message: a reply that is there
  # without one is looked for by its words alone.
  describe 'a reply without an answer that monomarket shows without a time' do
    let(:lost) { reply('Yes, it is in stock') }

    # monomarket takes the reply, and the connection breaks off.
    before do
      tickets.sole[:createdAt] = (now - 30.days).iso8601
      next_answers[:send] << Net::ReadTimeout
      leave(lost)
      tickets.sole[:messages] << message('2', sender: 'MERCHANT', authorName: 'Seller API', text: 'Yes, it is in stock')
      asked.clear
    end

    def look_after(wait)
      travel(wait)
      Inclamo::Marketplaces::Settle.call(connection.threads.sole.id)
      lost.reload
    end

    it 'is found by the first look for it' do
      expect(lost).to have_attributes(status: 'sent', source_id: nil)
      expect(look_after(16.seconds)).to have_attributes(status: 'sent', source_id: '2', external_error: nil)
    end

    it 'is found by a reading of the shop, and is not filed as an answer from the cabinet' do
      poll_after

      expect(lost.reload).to have_attributes(status: 'sent', source_id: '2')
      expect(conversation.messages.outgoing.count).to eq(1)
    end

    it 'is not sent again when somebody presses Retry after an hour in which monomarket gave no answer' do
      [16, 31, 76].each do |wait|
        next_answers[:request] << problem(503)
        look_after(wait.seconds)
      end
      expect(lost).to be_failed

      travel(1.hour)
      press_retry(lost)

      expect(leave(lost)).to have_attributes(status: 'sent', source_id: '2', external_error: nil)
      expect(sent).to be_empty
    end
  end

  # The request names its last message in short before the pages have it: then
  # the shop wrote something at the time of the reply, and it may be the reply.
  it 'does not send a reply without an answer again while only the request names the last message, which is the shop\'s' do
    next_answers[:send] << Net::ReadTimeout
    lost = leave(reply('Yes, it is in stock'))
    tickets.sole[:lastMessage] = message(2, Time.current, sender: 'MERCHANT', text: 'Yes, it is in stock').slice(:id, :sender, :text, :createdAt)
    [16, 31, 76].each do |wait|
      travel(wait.seconds)
      Inclamo::Marketplaces::Settle.call(connection.threads.sole.id)
    end
    expect(lost.reload).to have_attributes(status: 'failed', external_error: start_with('We could not check whether monomarket took the reply'))

    press_retry(lost)
    expect(leave(lost)).to be_failed
    expect(sent).to eq(['Yes, it is in stock'])

    # The pages have it now.
    tickets.sole[:messages] << message(2, 2.minutes.ago, sender: 'MERCHANT', text: 'Yes, it is in stock')
    press_retry(lost)
    expect(leave(lost)).to have_attributes(status: 'sent', source_id: '2', external_error: nil)
    expect(sent.size).to eq(1)
  end

  # monomarket limits each of its methods, and we keep under each limit
  # ourselves: that is nothing it has against a reply.
  describe 'a reply for which a call is used up for the moment' do
    # The jobs that come again, as [reply, when].
    def coming
      jobs = enqueued_jobs.select { |job| job['job_class'] == 'SendReplyJob' && job[:at] }
      jobs.map { |job| [job['arguments'].first, Time.zone.at(job[:at])] }
    end

    it "waits, when many of the AI agent's come at once behind a reading of many requests" do
      bot = AgentBot.find(connect_ai_agent(account, [connection.inbox]).agent_bot_id)
      38.times { |n| tickets << ticket("new#{n}", messages: [message(n + 10, now + 60)]) }
      poll_after
      asked.clear
      replies = Array.new(20) { |n| reply("Answer #{n}", "new#{n}", sender: bot) }
      clear_enqueued_jobs

      replies.each { |one| leave(one) }

      # Each looks at its request first: the reading has left ten such looks.
      expect(sent.size).to eq(10)
      expect(replies.map(&:status).uniq).to eq(['sent'])
      expect(coming).to eq(replies.last(10).map { |one| [one.id, 60.seconds.from_now] })
      travel(60.seconds)
      replies.last(10).each { |one| leave(one) }
      expect(sent).to eq(replies.map(&:content))
      expect(replies.map(&:source_id)).to eq((1..20).map { |n| "sent-#{n}" })
    end

    it 'goes on from the part it came to, before a later reply, and nobody takes the rest for lost' do
      stub_const('Inclamo::Marketplaces::Adapters::Monomarket::LIMITS', { list: 60, request: 60, messages: 120, send: 2 })
      long = reply('a' * 2500)
      later = reply('And one thing more')
      clear_enqueued_jobs

      leave(long)
      expect(sent.map(&:size)).to eq([1000])
      expect(coming).to eq([[long.id, 60.seconds.from_now]])
      [16, 31].each do |wait|
        travel(wait.seconds)
        Inclamo::Marketplaces::Settle.call(connection.threads.sole.id)
        leave(later)
        expect(long.reload).to have_attributes(status: 'sent', source_id: nil, external_error: nil)
      end
      expect(sent.size).to eq(1)

      2.times do
        travel(61.seconds)
        leave(long)
      end
      expect(sent.map(&:size)).to eq([1000, 1000, 500])
      expect(long).to have_attributes(status: 'sent', source_id: 'sent-3')
      travel(61.seconds)
      expect(leave(later)).to have_attributes(status: 'sent', source_id: 'sent-4')
    end

    it 'fails in the end for a reason that is true, and may be sent again' do
      stub_const('Inclamo::Marketplaces::MethodBudget::SHARE', 0)
      message = reply('Yes')
      10.times do
        expect(leave(message)).to be_sent
        travel(60.seconds)
      end

      expect(failure_of(message))
        .to eq('The helpdesk has used up the requests monomarket takes in a minute, so the reply was not sent. Send it again in a minute.')
      press_retry(message)
      expect(leave(message)).to be_sent
      stub_const('Inclamo::Marketplaces::MethodBudget::SHARE', 1)
      expect(leave(message)).to have_attributes(status: 'sent', source_id: 'sent-1')
    end

    it 'does not wait where monomarket itself asks to slow down' do
      next_answers[:send] << problem(429, headers: { 'Retry-After' => '30' })

      expect(failure_of(reply('Yes'))).to eq('monomarket asks us to slow down, so the reply was not sent. Send it again in a minute.')
    end
  end

  it 'keeps the words of a person as they are, with links and phones' do
    leave(reply('See https://example.com or call +15005550123'))

    expect(sent).to eq(['See https://example.com or call +15005550123'])
  end

  it 'lets no automatic text leave' do
    entry = Inclamo::ExternalChannels.for(connection.inbox)

    expect(%i[greeting out_of_office auto_resolve survey].map { |text| entry.allows?(text) }).to all(be(false))
  end
end
