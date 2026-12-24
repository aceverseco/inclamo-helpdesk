# frozen_string_literal: true

require 'rails_helper'

RSpec.describe Inclamo::WhatsappCloud::EventParts do
  def event(*values)
    { object: 'whatsapp_business_account', phone_number: '+1', whatsapp: { a: 'copy' },
      entry: values.map { |value| { id: 'business', changes: [{ field: 'messages', value: value }] } } }.with_indifferent_access
  end

  def message(id, from, **more)
    { id: id, from: from, type: 'text', text: { body: id }, **more }
  end

  def values_of(event)
    described_class.of(event).map { |part| part[:entry].sole[:changes].sole[:value] }
  end

  let(:contacts) { [{ wa_id: '111', profile: { name: 'Olena' } }, { wa_id: '222', user_id: 'UA.2', profile: { name: 'Taras' } }] }

  it 'answers an event with one message, one status or nothing it knows as it is' do
    single = [
      event({ contacts: contacts.first(1), messages: [message('m1', '111')] }), event({ statuses: [{ id: 'm1' }] }), event({ event: 'APPROVED' }),
      event(nil), event, { phone_number: '+1', messages: [message('m1', '111'), message('m2', '111')] }.with_indifferent_access, {}
    ]

    single.each { |one| expect(described_class.of(one)).to eq([one]) }
  end

  it 'makes one event of each message and status, in their order, with nothing else of the request' do
    whole = event({ metadata: { phone_number_id: 'n1' }, contacts: contacts, messages: [message('m1', '111'), message('m2', '222')] },
                  { metadata: { phone_number_id: 'n2' }, statuses: [{ id: 's1', recipient_id: '111' }, { id: 's2' }] })

    parts = described_class.of(whole)

    expect(parts.map { |part| part.slice(:object, :phone_number) }.uniq).to eq([{ 'object' => 'whatsapp_business_account', 'phone_number' => '+1' }])
    expect(parts.map(&:keys).uniq).to eq([%w[object phone_number entry]])
    ids = values_of(whole).map { |value| [value[:metadata][:phone_number_id], *value[:messages]&.pluck(:id), *value[:statuses]&.pluck(:id)] }
    expect(ids).to eq([%w[n1 m1], %w[n1 m2], %w[n2 s1], %w[n2 s2]])
  end

  it 'keeps a message and a status of one change, of which Chatwoot reads the status only' do
    values = values_of(event({ contacts: contacts, messages: [message('m1', '111')], statuses: [{ id: 's1', recipient_id: '222' }] }))

    expect(values.map(&:keys)).to eq([%w[contacts messages], %w[contacts statuses]])
    expect(values.map { |value| value[:contacts].pluck(:wa_id) }).to eq([['111'], ['222']])
  end

  it 'gives each message the contact it is from, by the number or by the id, and never another one' do
    messages = [message('m1', nil, from_user_id: 'UA.2'), message('m2', '111'), message('m3', '333')]
    values = values_of(event({ contacts: contacts, messages: messages }))

    expect(values.map { |value| value[:contacts].map { |contact| contact.dig(:profile, :name) } }).to eq([['Taras'], ['Olena'], []])
  end

  it 'takes the only contact for the only sender when Meta writes the number in two ways' do
    values = values_of(event({ contacts: contacts.first(1), messages: [message('m1', '0111'), message('m2', '0111')] }))

    expect(values.pluck(:contacts)).to eq([contacts.first(1).map(&:deep_stringify_keys)] * 2)
  end

  it 'leaves a change of an id beside its one message, and puts it before several' do
    change = { id: 'c1', type: 'system', system: { type: 'user_changed_user_id' } }

    expect(described_class.of(one = event({ messages: [message('m1', '111'), change] }))).to eq([one])
    expect(values_of(event({ messages: [message('m1', '111'), message('m2', '111'), change] })).map { |value| value[:messages].pluck(:id) })
      .to eq([['c1'], ['m1'], ['m2']])
  end

  it 'keeps the keys of an event as they are' do
    symbols = { object: 'whatsapp_business_account', entry: [{ changes: [{ value: { statuses: [{ id: 's1' }, { id: 's2' }] } }] }] }

    expect(described_class.of(symbols).map { |part| part.dig(:entry, 0, :changes, 0, :value, :statuses) }).to eq([[{ id: 's1' }], [{ id: 's2' }]])
  end
end
