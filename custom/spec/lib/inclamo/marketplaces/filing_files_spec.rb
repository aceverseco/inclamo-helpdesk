# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/ai_service_stubs')
require Rails.root.join('custom/spec/support/marketplace_conversations')

# The files of new messages: copied before anything is locked, and never in the
# way of the message they came with.
RSpec.describe Inclamo::Marketplaces::Filing do
  include ActiveJob::TestHelper
  include AiServiceStubs

  include_context 'with dialogs filed'

  let(:errors) { Inclamo::Marketplaces::Error }
  let(:picture) { Rails.root.join('spec/assets/avatar.png').binread }
  let(:document) { "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n1 0 obj\n<<>>\nendobj\ntrailer\n<<>>\n%%EOF".b }

  def file(name, ref: name, content_type: nil)
    Inclamo::Marketplaces::Values::RemoteFile.new(name: name, content_type: content_type, size: nil, ref: ref)
  end

  def files_of(message)
    message.attachments.order(:id).map { |attachment| [attachment.file.filename.to_s, attachment.file_type, attachment.file.content_type] }
  end

  # Seconds, by the clock that ends the copying.
  def each_copy_takes(seconds)
    clock = 0
    allow_any_instance_of(described_class::Files).to receive(:now) { clock } # rubocop:disable RSpec/AnyInstance
    allow(ActiveStorage::Blob).to receive(:create_and_upload!).and_wrap_original do |original, **file|
      clock += seconds
      original.call(**file)
    end
  end

  it 'come with their message, as what they are' do
    market.files.merge!('red.png' => picture, 'order' => document)
    market.write('101:7', 'This one', files: [file('red.png'), file('order.pdf', ref: 'order', content_type: 'application/pdf')])
    market.write('101:7', nil, files: [file('red.png', content_type: 'text/plain')])

    poll

    expect(lines.map(&:content)).to eq(['This one', nil])
    expect(files_of(lines.first)).to eq([['red.png', 'image', 'image/png'], ['order.pdf', 'file', 'application/pdf']])
    expect(files_of(lines.last)).to eq([['red.png', 'image', 'image/png']])
    expect(lines.first.attachments.sort_by(&:id).map { |one| one.file.blob.open(&:read) }).to eq([picture, document])
  end

  it "of the shop's own answer come too, and leave for nobody" do
    market.files['red.png'] = picture
    market.write('101:7')
    market.write('101:7', nil, author: :shop, files: [file('red.png')])
    poll

    perform_enqueued_jobs(only: SendReplyJob)

    expect(lines.last).to have_attributes(message_type: 'outgoing', status: 'delivered')
    expect(files_of(lines.last).size).to eq(1)
  end

  it 'are asked for without a transaction, before the conversation is there' do
    open = nil
    market.files['red.png'] = picture
    market.write('101:7', files: [file('red.png')])
    market.meanwhile[[:file, 'red.png']] = -> { open = [ActiveRecord::Base.connection.open_transactions, Conversation.count] }
    outside = ActiveRecord::Base.connection.open_transactions

    poll

    expect(open).to eq([outside, 0])
  end

  describe 'that do not come' do
    before do
      connect_ai_agent(account, [inbox])
      market.files.merge!('red.png' => picture, 'blue.png' => picture)
    end

    it 'have a line in their place, and the message, its other files and later messages come in' do
      market.write('101:7', 'These two', files: [file('red.png'), file('gone.png'), file('blue.png')])
      market.write('101:7', 'Good day')

      poll

      expect(shown).to eq([['incoming', "These two\n[File \"gone.png\" could not be copied. See it on Test Market.]"], ['incoming', 'Good day']])
      expect(files_of(lines.first).map(&:first)).to eq(%w[red.png blue.png])
      expect(turns.call.size).to eq(2)
      expect(shop.reload.problem).to be_nil
    end

    it "have the line in the account's language, also where the message is nothing else" do
      account.update!(locale: 'uk')
      market.write('101:7', nil, files: [file('gone.png')])

      poll

      expect(shown).to eq([['incoming', '[Файл «gone.png» не вдалося скопіювати. Його видно на Test Market.]']])
    end

    it 'are asked for twice where that may help, and once where it cannot' do
      market.write('101:7', files: [file('red.png')])
      market.failures[[:file, 'red.png']] = errors::Unavailable.new('test answered 500')
      poll
      expect(calls(:file).size).to eq(2)
      expect(lines.sole.content).to include('red.png')

      test_market.calls.clear
      market.failures.clear
      market.write('101:8', files: [file('red.png')])
      market.meanwhile[[:file, 'red.png']] = -> { raise errors::Timeout, 'test did not answer' }
      poll_again
      expect(calls(:file).size).to eq(2)
      expect(files_of(lines('101:8').sole).size).to eq(1)

      test_market.calls.clear
      market.failures[[:file, 'red.png']] = errors::Refused.new('a file of test was not fetched', reason: :file_too_large)
      market.write('101:9', files: [file('red.png')])
      poll_again
      expect(calls(:file).size).to eq(1)
      expect(lines('101:9').sole.content).to include('red.png')
    end

    it 'cost nothing but themselves when our own storage does not take them, and are not named in the log' do
      logged = []
      allow(Rails.logger).to receive(:warn) { |line| logged << line }
      allow(ActiveStorage::Blob).to receive(:create_and_upload!).and_raise(IOError, 'no space for red.png')
      market.write('101:7', files: [file('red.png')])

      poll

      expect(lines.sole.content).to eq("Good day\n[File \"red.png\" could not be copied. See it on Test Market.]")
      expect(logged.join).to include('IOError').and(satisfy { |text| text.exclude?('red.png') && text.exclude?('Good day') })
    end
  end

  it 'end the reading, and nothing is filed without them, when the platform asks to slow down or refuses the key' do
    market.files['red.png'] = picture
    market.write('101:7', files: [file('red.png')])
    market.failures[[:file, 'red.png']] = errors::Throttled.new('test answered 429', retry_after: 600)
    poll
    expect(conversation).to be_nil
    expect(dialog('101:7')).to have_attributes(waiting?: true, failures: 0)
    expect(shop.feeds.pluck(:next_poll_at)).to all(be >= 10.minutes.from_now)

    market.failures[[:file, 'red.png']] = errors::Unauthorized.new('test answered 401')
    travel(11.minutes)
    poll
    expect(shop.reload).to be_refused
    expect(conversation).to be_nil
  end

  it 'that are many are copied over several readings, and the order stays' do
    3.times { |n| market.write('101:7', "Picture #{n}", files: [file("#{n}.png"), file("#{n}b.png")]) }
    market.write('101:7', 'That is all')
    3.times { |n| market.files.merge!("#{n}.png" => picture, "#{n}b.png" => picture) }
    each_copy_takes(11)

    perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { poll }
    expect(lines.map(&:content)).to eq(['Picture 0'])
    expect(dialog('101:7')).to have_attributes(waiting?: true, failures: 0, read_after: nil)
    expect(shop.reload.problem).to be_nil
    expect(shop.feeds.pluck(:next_poll_at)).to all(eq(Time.current))

    2.times { poll_again }
    expect(lines.map(&:content)).to eq(['Picture 0', 'Picture 1', 'Picture 2', 'That is all'])
    expect(lines.map { |line| line.attachments.size }).to eq([2, 2, 2, 0])
    expect(dialog('101:7')).not_to be_waiting
  end

  it 'that alone take more than the time there is do not keep their message out' do
    files = Array.new(4) { |n| "#{n}.png" }
    market.write('101:7', 'All of them', files: files.map { |name| file(name) })
    files.each { |name| market.files[name] = picture }
    each_copy_takes(11)

    poll

    expect(lines.sole.content).to eq("All of them\n[File \"3.png\" could not be copied. See it on Test Market.]")
    expect(lines.sole.attachments.size).to eq(3)
    expect(dialog('101:7')).not_to be_waiting
  end

  it 'that are many do not have the AI agent answer what the shop has answered further on' do
    connect_ai_agent(account, [inbox])
    3.times { |n| market.write('101:7', "Picture #{n}", files: [file("#{n}.png"), file("#{n}b.png")], at: (30 - n).seconds.ago) }
    market.write('101:7', 'We have these', author: :shop, at: 10.seconds.ago)
    3.times { |n| market.files.merge!("#{n}.png" => picture, "#{n}b.png" => picture) }
    each_copy_takes(11)

    poll
    expect(lines.map(&:content)).to eq(['Picture 0'])
    expect(conversation).to have_attributes(status: 'open', ai_assignee: nil)

    2.times { poll_again }
    expect(lines.last.content).to eq('We have these')
    expect(turns.call).to be_empty
  end

  describe 'that come drop by drop' do
    before do
      stub_const("#{described_class::Files}::TIME_LIMIT", 0.2)
      market.files.merge!('red.png' => picture, 'slow.png' => picture)
      market.meanwhile[[:file, 'slow.png']] = -> { sleep(10) }
    end

    def seconds
      started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      yield
      Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at
    end

    it 'end with the time there is: their message waits for the next reading, which has the time for it' do
      market.write('101:7', 'This one', files: [file('red.png')])
      market.write('101:7', 'And that one', files: [file('slow.png')])

      expect(seconds { poll }).to be < 5
      expect(lines.map(&:content)).to eq(['This one'])
      expect(dialog('101:7')).to have_attributes(waiting?: true, failures: 0)

      stub_const("#{described_class::Files}::TIME_LIMIT", 10) # However busy the machine is.
      poll_again
      expect(lines.map(&:content)).to eq(['This one', 'And that one'])
      expect(files_of(lines.last).map(&:first)).to eq(['slow.png'])
    end

    it 'have a line in their place where their message is the first one' do
      market.write('101:7', 'This one', files: [file('slow.png')])
      market.write('101:7', 'Good day')

      expect(seconds { poll }).to be < 5
      expect(lines.map(&:content)).to eq(["This one\n[File \"slow.png\" could not be copied. See it on Test Market.]", 'Good day'])
    end
  end

  describe 'of a Prom shop' do
    let(:prom) { create(:inclamo_marketplace_connection, :with_inbox, started_at: 1.day.ago) }
    let(:thread) { create(:inclamo_marketplace_thread, connection: prom, site: 'prom', external_id: '900_500_buyer') }

    before do
      allow(Resolv).to receive(:getaddresses).and_return(['93.184.216.34'])
      allow(GlobalConfigService).to receive(:load).and_call_original
      allow(GlobalConfigService).to receive(:load).with('MAXIMUM_FILE_UPLOAD_SIZE', anything).and_return(1)
    end

    it 'come in within the limit and from outside our network, and the others are named' do
      answer = { status: 200, headers: { 'Content-Type' => 'application/octet-stream' } }
      stub_request(:get, 'https://images.example/red.png').to_return(**answer, body: picture)
      stub_request(:get, 'https://images.example/big.png').to_return(**answer, body: 'x' * 2.megabytes)
      stub_request(:get, 'https://images.example/broken.png').to_timeout
      refs = %w[https://images.example/red.png https://images.example/big.png https://images.example/broken.png http://127.0.0.1/inside.png]
      message = Inclamo::Marketplaces::Values::RemoteMessage.new(
        external_id: '7', author: :buyer, text: 'These', label: nil, files: refs.map { |ref| file(File.basename(ref), ref: ref) },
        written_at: Time.current, edited_at: nil, delivery: nil, reason: nil, subject: nil
      )

      expect(described_class.call(thread, messages: [message], buyer: nil)).to be(true)

      filed = Message.find_by!(inbox: prom.inbox)
      expect(files_of(filed)).to eq([['red.png', 'image', 'image/png']])
      expect(filed.content.lines.map { |line| line[/"(.+)"/, 1] }).to eq([nil, 'big.png', 'broken.png', 'inside.png'])
    end
  end

  it 'leave nothing behind when their message is not filed after all' do
    market.files['red.png'] = picture
    market.write('101:7', files: [file('red.png')])
    market.meanwhile[[:file, 'red.png']] = -> { Inclamo::MarketplaceConnection.find(shop.id).disconnect! }

    expect { perform_enqueued_jobs(only: ActiveStorage::PurgeJob) { poll } }.not_to change(ActiveStorage::Blob, :count)
    expect(calls(:file)).not_to be_empty
  end
end
