# frozen_string_literal: true

require 'rails_helper'

# What the base class answers for a platform that says nothing of its own.
RSpec.describe Inclamo::Marketplaces::Adapter do
  let(:values) { Inclamo::Marketplaces::Values }
  let(:adapter) { described_class.new(build(:inclamo_marketplace_connection), purpose: :reply) }

  def unit(text: nil, files: [])
    values::Unit.new(kind: :text, text: text, files: files)
  end

  def file(name, size)
    values::RemoteFile.new(name: name, content_type: 'image/png', size: size, ref: nil)
  end

  it 'has the documented defaults' do
    expect(described_class).to have_attributes(author_roles?: true, thread_ids_unique?: false, oauth?: false, renew_ahead: 120)
    expect(described_class.settle_after(:unknown)).to eq([15, 45, 120])
    expect(adapter.keep_alive).to be_nil
  end

  it 'answers for no platform' do
    %i[key title counterpart credential_fields rules requests_per_minute].each do |fact|
      expect { described_class.public_send(fact) }.to raise_error(NotImplementedError)
    end
    expect { adapter.check }.to raise_error(NotImplementedError)
  end

  describe '#fingerprint' do
    it 'knows a text whatever became of its spaces' do
      expect(adapter.fingerprint(unit(text: "Good day!\n\n It is  in stock. "))).to eq(adapter.fingerprint(unit(text: 'Good day! It is in stock.')))
      expect(adapter.fingerprint(unit(text: 'Good day!'))).not_to eq(adapter.fingerprint(unit(text: 'Good day')))
    end

    it 'knows files by their names and sizes, and nothing by nothing' do
      one = adapter.fingerprint(unit(files: [file('lamp.png', 10)]))

      expect(adapter.fingerprint(unit(files: [file('lamp.png', 10)]))).to eq(one)
      expect(adapter.fingerprint(unit(files: [file('lamp.png', 11)]))).not_to eq(one)
      expect(adapter.fingerprint(unit(text: ' '))).to be_nil
    end
  end
end
