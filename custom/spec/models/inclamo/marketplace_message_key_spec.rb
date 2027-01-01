# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::MarketplaceMessageKey do
  let(:thread) { create(:inclamo_marketplace_thread) }

  it 'holds a message of a dialog once, whatever became of it' do
    create(:inclamo_marketplace_message_key, thread: thread, external_id: '71')

    %w[received skipped sent].each do |kind|
      expect { create(:inclamo_marketplace_message_key, thread: thread, external_id: '71', kind: kind) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  it 'tells a message that is being tried from one that is here and one that was passed over' do
    tried = create(:inclamo_marketplace_message_key, attempts: 1)
    filed = create(:inclamo_marketplace_message_key, chatwoot_message_id: 5)
    passed_over = create(:inclamo_marketplace_message_key, kind: 'skipped', reason: 'passed_over')
    past = create(:inclamo_marketplace_message_key, kind: 'skipped', reason: 'past')
    all = [tried, filed, passed_over, past]

    expect([described_class.tried, all.select(&:tried?)]).to all(eq([tried]))
    expect([described_class.passed_over, all.select(&:passed_over?)]).to all(eq([passed_over]))
  end

  # Asked for every shop after each reading, among all the keys there are.
  it 'finds those that were passed over by an index of their own' do
    plan = described_class.transaction do
      described_class.connection.execute('SET LOCAL enable_seqscan = off')
      described_class.passed_over.where(thread_id: thread.id).explain.inspect
    end

    expect(plan).to include('index_inclamo_marketplace_message_keys_passed_over')
  end

  # Asked several times for each reply that leaves.
  it 'finds the parts of a reply by the index of the parts' do
    plan = described_class.transaction do
      described_class.connection.execute('SET LOCAL enable_seqscan = off')
      described_class.parts_of(5).explain.inspect
    end

    expect(plan).to include('index_inclamo_marketplace_message_keys_on_part')
  end

  it 'loses the mark of one nobody was told of only after it is saved with it' do
    key = create(:inclamo_marketplace_message_key, thread: thread, untold: true)
    expect(key.reload).not_to be_untold

    key.update_columns(untold: true)
    key.reload.update!(checks: 1)
    expect(key.reload).to be_untold
  end

  it 'lets two dialogs have a message of one number' do
    create(:inclamo_marketplace_message_key, thread: thread, external_id: '71')

    expect(create(:inclamo_marketplace_message_key, external_id: '71')).to be_persisted
  end

  it 'holds each part of a reply once, also while the platform has not named it' do
    part = ->(number, **more) { create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: 5, part: number, **more) }
    part.call(0, kind: 'pending', external_id: nil)

    expect(part.call(1, kind: 'pending', external_id: nil)).to be_persisted
    expect { part.call(0, kind: 'sent', external_id: '72') }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it 'tells the parts of a reply that have not left from those nobody answered for, the first one first' do
    part = lambda do |number, **more|
      create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: 5, part: number, external_id: nil, **more)
    end
    laid_out = part.call(1, kind: 'pending')
    uncertain = part.call(2, kind: 'pending', attempts: 1)
    waiting = part.call(3, kind: 'sent', attempts: 1, delivery: 'waiting')
    create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: 5, kind: 'received')

    expect(described_class.parts_of(5)).to eq([waiting, uncertain, laid_out])
    expect(described_class.laid_out).to eq([laid_out])
    expect(described_class.uncertain).to eq([uncertain])
    expect([waiting, uncertain, laid_out].map(&:uncertain?)).to eq([false, true, false])
    expect([waiting.waiting?, waiting.blocked?, laid_out.waiting?]).to eq([true, false, false])
  end

  describe '#behind?' do
    let(:key) { create(:inclamo_marketplace_message_key, thread: thread, chatwoot_message_id: 5) }

    def shown(edited_at, unreadable: false)
      Inclamo::Marketplaces::Values::RemoteMessage.new(external_id: '71', author: :buyer, text: 'Size 43?', label: nil, files: [],
                                                       written_at: 1.hour.ago, edited_at: edited_at, delivery: nil, reason: nil, subject: nil,
                                                       unreadable: unreadable)
    end

    it 'is so for one that was corrected since its text was taken, or that was never known to be' do
      expect(key).to be_behind(shown(1.minute.ago))
      key.update!(edited_at: 1.minute.ago)
      expect(key).not_to be_behind(shown(key.edited_at))
      expect(key).to be_behind(shown(key.edited_at + 1))
    end

    it 'is not so for one that nobody corrected, that cannot be read, or that has no line here' do
      expect(key).not_to be_behind(shown(nil))
      expect(key).not_to be_behind(shown(1.minute.ago, unreadable: true))
      expect(build(:inclamo_marketplace_message_key, attempts: 1)).not_to be_behind(shown(1.minute.ago))
      passed_over = build(:inclamo_marketplace_message_key, kind: 'skipped', reason: 'passed_over', chatwoot_message_id: 5)
      expect(passed_over).not_to be_behind(shown(1.minute.ago))
    end
  end

  it 'lets several messages of the platform be shown as one, which has no parts' do
    keys = create_list(:inclamo_marketplace_message_key, 2, thread: thread, chatwoot_message_id: 5)

    expect(keys).to all(be_persisted)
  end

  it 'asks for the number of a message that came from the platform, and for a known kind' do
    expect(build(:inclamo_marketplace_message_key, external_id: nil)).not_to be_valid
    expect(build(:inclamo_marketplace_message_key, kind: 'skipped', external_id: nil)).to be_valid
    expect(build(:inclamo_marketplace_message_key, delivery: 'lost')).not_to be_valid
    expect { build(:inclamo_marketplace_message_key, kind: 'lost') }.to raise_error(ArgumentError)
    expect { build(:inclamo_marketplace_message_key, thread: thread, external_id: '1', kind: nil).save!(validate: false) }
      .to raise_error(ActiveRecord::NotNullViolation)
  end
end
