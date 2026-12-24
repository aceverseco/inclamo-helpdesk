# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_stubs')

RSpec.describe Inclamo::Meta::BindingEditor do
  let(:account) { create(:account) }
  let(:user) { create(:user, account: account) }
  let(:place) { Inclamo::Meta::PublicationRef::Place.new(network: 'facebook', source_id: '1', publication_id: '1_2') }
  let(:editor) { described_class.new(account_id: account.id, place: place, user: user) }
  let(:boot) { { product_gid: 'gid://shopify/Product/501' } }
  let(:link) { { url: 'https://shop.example.com/' } }

  it 'records a first choice, replaces it and clears it, raising the revision each time' do
    expect(editor.write!(revision: 0, choice: boot)).to have_attributes(**boot, url: nil, revision: 1, updated_by: user)
    expect(editor.write!(revision: 1, choice: link)).to have_attributes(**link, product_gid: nil, revision: 2)
    expect(editor.write!(revision: 2)).to have_attributes(product_gid: nil, url: nil, revision: 3)
    expect(Inclamo::MetaPostBinding.count).to eq(1)
  end

  it 'changes nothing for the choice that is there already' do
    first = editor.write!(revision: 0, choice: boot)
    other = described_class.new(account_id: account.id, place: place, user: create(:user, account: account))

    expect(other.write!(revision: 1, choice: boot)).to have_attributes(revision: 1, updated_by: user, updated_at: first.reload.updated_at)
  end

  it 'has nothing to clear where nothing was chosen' do
    expect(editor.write!(revision: 0)).to have_attributes(revision: 0)
    expect(Inclamo::MetaPostBinding.count).to eq(0)

    editor.write!(revision: 0, choice: boot)
    editor.write!(revision: 1)
    expect(editor.write!(revision: 2)).to have_attributes(revision: 2)
  end

  it 'does not write over a choice the writer has not seen, and says what it is' do
    editor.write!(revision: 0, choice: boot)
    editor.write!(revision: 1, choice: link)

    [0, 1, 3].each do |stale|
      expect { editor.write!(revision: stale, choice: boot) }.to raise_error(described_class::Conflict) { |e| expect(e.current).to have_attributes(**link, revision: 2) }
      expect { editor.seen!(stale) }.to raise_error(described_class::Conflict)
    end
    expect(editor.seen!(2)).to have_attributes(**link, revision: 2)
  end

  it 'does not bring a cleared choice back from an editor left open' do
    editor.write!(revision: 0, choice: boot)
    editor.write!(revision: 1)

    expect { editor.write!(revision: 0, choice: boot) }.to raise_error(described_class::Conflict)
    expect { editor.write!(revision: 1, choice: boot) }.to raise_error(described_class::Conflict)
    expect(editor.current).not_to be_chosen
  end

  it 'refuses a revision for a publication without one' do
    expect { editor.write!(revision: 1, choice: boot) }.to raise_error(described_class::Conflict) { |e| expect(e.current).to be_nil }
  end

  it 'keeps the same publication of two accounts apart' do
    stranger = create(:account)
    editor.write!(revision: 0, choice: boot)

    described_class.new(account_id: stranger.id, place: place, user: create(:user, account: stranger)).write!(revision: 0, choice: link)

    expect(editor.current).to have_attributes(**boot, revision: 1)
  end

  # Two people choose at the same moment, each with a database connection of
  # their own, so this runs outside the examples' transaction and removes what
  # it made.
  describe 'at the same moment' do
    self.use_transactional_tests = false

    after do
      Inclamo::MetaPostBinding.where(account_id: account.id).delete_all
      ids = [account.id, user.id]
      NotificationSetting.where(account_id: ids.first).delete_all
      AccountUser.where(account_id: ids.first).delete_all
      Account.where(id: ids.first).delete_all
      User.where(id: ids.last).delete_all
    end

    def together(revision, choices)
      editor
      ready = Queue.new
      choices.map do |choice|
        Thread.new do
          ActiveRecord::Base.connection_pool.with_connection do
            ready.pop
            described_class.new(account_id: account.id, place: place, user: user).write!(revision: revision, choice: choice)
          rescue described_class::Conflict => e
            e
          end
        end
      end.tap { choices.size.times { ready << :go } }.map(&:value)
    end

    it 'lets one first choice in and shows it to the other' do
      # Both have found nothing before either writes.
      allow(Inclamo::MetaPostBinding).to receive(:new).and_wrap_original do |original, *arguments|
        sleep 0.3
        original.call(*arguments)
      end

      results = together(0, [boot, link])

      expect(Inclamo::MetaPostBinding).to have_received(:new).twice
      saved, refused = results.partition { |one| one.is_a?(Inclamo::MetaPostBinding) }
      expect([saved.size, refused.size]).to eq([1, 1])
      expect(refused.first.current).to have_attributes(revision: 1, choice: saved.first.choice)
      expect(Inclamo::MetaPostBinding.where(account_id: account.id).count).to eq(1)
    end

    it 'lets one of two replacements in' do
      editor.write!(revision: 0, choice: boot)

      results = together(1, [link, {}])

      expect(results.count { |one| one.is_a?(described_class::Conflict) }).to eq(1)
      expect(editor.current.revision).to eq(2)
    end
  end
end
