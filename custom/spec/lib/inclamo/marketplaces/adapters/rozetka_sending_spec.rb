# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/marketplace_adapter_contract')
require Rails.root.join('custom/spec/support/rozetka_chats')

# How a reply leaves for a buyer on Rozetka. Every number, name and key is made up.
RSpec.describe Inclamo::Marketplaces::Adapters::Rozetka do
  include_context 'with a shop on Rozetka'

  let(:file) { Inclamo::Marketplaces::Values::ReplyFile.new(name: 'lamp.png', content_type: 'image/png', size: 4, url: nil, opener: nil) }

  def unit(text, files: [])
    Inclamo::Marketplaces::Values::Unit.new(kind: :text, text: text, files: files)
  end

  # Rozetka's answer to a message it took.
  def sent(**fields)
    rozetka_success(rozetka_message(9, 'Good day', now, sender: 2, status: 0).merge(fields))
  end

  def deliver(answer = sent, thread: rozetka_thread(1), text: 'Good day')
    stub_request(:post, RozetkaChats::ROZETKA_CREATE).to_return(answer) if answer
    rozetka(:reply).deliver(thread, unit(text))
  end

  it_behaves_like 'a marketplace adapter that sends' do
    let(:dialog) { build(:inclamo_marketplace_thread, connection: connection, external_id: '1', buyer_id: '700') }

    let(:got) { [] }

    def platform_takes(how)
      stub = stub_request(:post, RozetkaChats::ROZETKA_CREATE)
      return stub.to_timeout if how == :silent

      stub.to_return do |request|
        got << request
        how == :message ? sent : rozetka_answer(how)
      end
    end

    def asked
      got.size
    end

    def shown(unit)
      row = rozetka_message(9, unit.text, Time.current, sender: 2).deep_stringify_keys
      described_class::Entry.new(row, '1', Time.current).remote
    end
  end

  describe '#plan' do
    def plan(text, files: [])
      rozetka(:reply).plan(Inclamo::Marketplaces::Values::Reply.new(text: text, files: files))
    end

    it 'gives a text as one message' do
      expect(plan("Good day.\n\nIt is on its way.").map(&:to_h)).to eq([{ kind: :text, text: "Good day.\n\nIt is on its way.", files: [] }])
    end

    it 'divides a text over 4000 characters between two sentences' do
      sentence = "#{'a' * 98}. "
      texts = plan(sentence * 50).map(&:text)

      expect(texts.map(&:length)).to eq([3999, 999])
      expect(texts).to all(end_with('.'))
      expect(plan('я' * 4000).size).to eq(1)
      expect(plan('я' * 4001).map { |one| one.text.length }).to eq([4000, 1])
    end

    it 'takes no file, and nothing of a reply with one' do
      expect { plan('Good day', files: [file]) }.to raise_error(errors::Refused) { |error| expect(error.reason).to eq(:files_not_built) }
    end
  end

  describe '#deliver' do
    it 'writes to the buyer of the chat, without an e-mail and without a file' do
      expect(deliver).to have_attributes(external_id: '9', state: :waiting, reason: nil)

      expect(a_request(:post, RozetkaChats::ROZETKA_CREATE)
        .with(headers: { 'Authorization' => "Bearer #{RozetkaChats::ROZETKA_KEY}", 'Content-Type' => 'application/json' }) do |request|
          JSON.parse(request.body) == { 'chat_id' => 1, 'receiver_id' => 700, 'body' => 'Good day', 'sendEmailUser' => 0 }
        end).to have_been_made.once
    end

    it 'takes only a blocked one for the end of it' do
      { 0 => nil, 1 => nil, 2 => :blocked_by_moderator, 3 => nil, 4 => :blocked_automatically, 5 => nil, nil => nil, 9 => nil,
        '4' => :blocked_automatically }.each do |status, reason|
        delivery = deliver(sent(status: status))

        expect([delivery.state, delivery.reason]).to eq([reason ? :blocked : :waiting, reason]), "for #{status.inspect}"
      end
    end

    it 'has no number where Rozetka names none' do
      [nil, 0, ''].each { |id| expect(deliver(sent(id: id))).to have_attributes(external_id: nil, state: :waiting) }
    end

    # The message may be there: only a look at the chat can tell.
    it 'does not know what became of it when the answer is lost, or a failure that comes after it was saved' do
      stub_request(:post, RozetkaChats::ROZETKA_CREATE).to_timeout
      expect { deliver(nil) }.to raise_error(errors::Timeout) { |error| expect(error).to be_outcome_unknown }

      [rozetka_failure(1016), rozetka_failure(0), rozetka_failure(1003), rozetka_failure(1015), rozetka_failure(5503), { status: 502 },
       { status: 200, body: '<html></html>' }, { status: 200, body: '{}' }].each do |answer|
        expect { deliver(answer) }.to raise_error(errors::Unavailable) { |error| expect(error).to be_outcome_unknown }, answer.inspect
      end
    end

    it 'knows that a refused one did not leave' do
      { 1005 => errors::Refused, 1010 => errors::Forbidden, 1012 => errors::Refused, 1019 => errors::NotFound, 1020 => errors::Unauthorized,
        1021 => errors::NotFound }.each do |code, expected|
        expect { deliver(rozetka_failure(code)) }
          .to raise_error(an_instance_of(expected), /#{code}/) { |error| expect(error).not_to be_outcome_unknown }
      end
    end

    # A key has the rights of its role, and nobody can give it another one.
    it 'asks for a key of another role when the role may not write' do
      said = lambda do |locale|
        deliver(rozetka_failure(1010))
      rescue errors::Forbidden => e
        Inclamo::Marketplaces::NotSent.for(e, described_class).sentence(locale)
      end

      expect(said.call('en')).to eq('The role of the key may not send messages. An administrator can make a key for a role that has ' \
                                    '"Messages with buyers" in the Rozetka cabinet and enter it in Settings, Marketplaces.')
      expect(said.call('uk')).to eq('Роль ключа не дозволяє надсилати повідомлення. Адміністратор може створити в кабінеті Rozetka ключ для ролі ' \
                                    'з доступом «Листування з покупцями» і ввести його в «Налаштування», «Маркетплейси».')
    end

    it 'never asks with a file, or without a buyer' do
      expect { rozetka(:reply).deliver(rozetka_thread(1), unit('Good day', files: [file])) }
        .to raise_error(errors::Refused) { |error| expect(error.reason).to eq(:files_not_built) }
      # A dialog whose buyer nobody named goes by its own number here: that is some other person's.
      [nil, '', '1'].each { |buyer| expect { deliver(thread: rozetka_thread(1, buyer_id: buyer)) }.to raise_error(errors::NotFound), buyer.inspect }

      expect(a_request(:any, /api-seller/)).not_to have_been_made
    end

    # Nothing says that a text comes back letter for letter, and a reply that
    # is not known again would be sent a second time.
    it 'is known again whatever Rozetka makes of its signs and lines' do
      reply = unit("Добрий день! Об'єм – 5 л, ціна \"100\" грн.\n\nГарного дня \u{1F60A}")
      shown = ["Добрий день! Об'єм – 5 л, ціна \"100\" грн.\n\nГарного дня \u{1F60A}",
               'Добрий день! Об&#039;єм &ndash; 5 л, ціна &quot;100&quot; грн.<br /><br />Гарного дня ',
               "Добрий день! Об'єм – 5 л, ціна \"100\" грн. Гарного дня ?"]
      prints = shown.map { |text| rozetka.fingerprint(unit(text)) }
      wordless = unit(nil, files: [file])

      expect(prints).to all(eq(rozetka.fingerprint(reply)))
      expect(rozetka.fingerprint(unit('Добрий день! Об\'єм – 6 л'))).not_to eq(prints.first)
      expect(rozetka.fingerprint(unit("\u{1F44D}"))).to be_present.and(satisfy { |one| one != rozetka.fingerprint(unit('?')) })
      expect(rozetka.fingerprint(wordless)).to be_present.and(satisfy { |one| one != rozetka.fingerprint(unit(nil, files: [file.with(size: 5)])) })
    end

    # That Rozetka writes the time of Kyiv is a guess.
    it 'reports a time that is not ours, in words without the message' do
      allow(Rails.logger).to receive(:error)
      [now, now - 5.minutes, now + 5.minutes].each { |time| deliver(sent(created: kyiv(time))) }
      deliver(sent(created: nil))
      expect(Rails.logger).not_to have_received(:error)

      deliver(sent(created: '2026-12-28 10:00:00'))
      expect(Rails.logger).to have_received(:error).once.with("[inclamo] the time in rozetka's answer is -120 minutes from ours: is it of Kyiv?")
    end
  end
end
