# frozen_string_literal: true

require 'rails_helper'
require 'rake'
require Rails.root.join('custom/spec/support/rozetka_public')

RSpec.describe Inclamo::Erasure::MarketplaceAuthor do
  include_context 'with public texts on Rozetka'

  before do
    others = [comment_under(1, 2, 'It is warm, Pat', now - 3.hours, shop: true),
              comment_under(1, 3, 'I ask too', now - 2.hours).merge(name: 'Sam Example')]
    item_comments.push(item_comment(1, 'Is it warm?', now - 1.day, children: others),
                       item_comment(2, 'Good lamp', now - 2.days, type: 'comment', dignity: 'Bright',
                                                                  children: [comment_under(2, 4, 'Thank you, Pat', now, shop: true)]),
                       item_comment(5, 'Not mine', now, name: 'Sam Example'))
    reading
  end

  def author(name = 'Pat Example', **)
    described_class.new(shop, name: name, **)
  end

  def kept
    ids = shop.threads.select(:id)
    Inclamo::MarketplacePublicText.where(thread_id: ids).map { |row| row.attributes.to_json }.join
  end

  def shown
    Inclamo::Marketplaces::PublicEntries.new(account.id, account.inboxes).page.rows.map(&:external_id)
  end

  it 'finds everything somebody wrote under a name, the latest entry first' do
    expect(author(' pat  example ').find.map { |one| [one.entry.external_id, one.texts.map(&:text)] })
      .to eq([['item-comment:1', ['Is it warm?']], ['item-comment:2', ['Good lamp']]])
    expect(author('Pat').find).to be_empty
  end

  it 'erases the name and the texts, with the answers where nobody else has written, and nothing brings them back' do
    expect(author.erase).to eq(2)
    travel(15.minutes)
    reading

    expect(kept).not_to match(/Pat Example|Is it warm|Good lamp|Bright|Thank you/)
    expect(texts_of('item-comment:1').map { |author, text, _state| [author, text] })
      .to eq([['buyer', nil], ['shop', 'It is warm, Pat'], ['buyer', 'I ask too']])
    expect(shown).to contain_exactly('item-comment:1', 'item-comment:5')
  end

  # As where another connection still had a key of this shop when it got its own.
  it 'brings nothing back where the key of the shop is undone and entered once more' do
    author.erase
    travel(15.minutes)
    shop.update!(key_entered_at: Time.current)
    reading
    shop.refuse!('connected_elsewhere') { shop.undo_key! }

    travel(15.minutes)
    shop.update!(status: 'connected', problem: nil, problem_at: nil, key_entered_at: Time.current)
    reading

    expect(kept).not_to match(/Pat Example|Is it warm|Good lamp|Bright|Thank you/)
    expect(texts_of('item-comment:1').last.second).to eq('I ask too')
  end

  it 'erases one of two people with one name' do
    entry = public_entry('item-comment:2')

    expect(author(entry: entry.id).erase).to eq(1)

    expect(texts_of('item-comment:1').first.second).to eq('Is it warm?')
    expect(entry.public_texts.pluck(:text)).to all(be_nil)
  end

  it 'leaves a shop alone that only has somebody of the same name' do
    other = create(:inclamo_marketplace_connection, :with_inbox, platform: 'rozetka')
    theirs = create(:inclamo_marketplace_public_text, thread: create(:inclamo_marketplace_thread, :question, connection: other))

    author.erase

    expect(theirs.reload).to have_attributes(text: 'Is it warm?', erased_at: nil)
  end

  describe 'the command' do
    before { Rails.application.load_tasks unless Rake::Task.task_defined?('inclamo:erasure:marketplace_author') }

    def run(**env)
      Rake::Task['inclamo:erasure:marketplace_author'].reenable
      with_modified_env(CONNECTION: shop.id.to_s, NAME: 'Pat Example', ENTRY: nil, CONFIRM: nil, **env) do
        Rake::Task['inclamo:erasure:marketplace_author'].invoke
      end
    end

    it 'lists what it would erase, and erases only when that is confirmed' do
      first, second = %w[item-comment:1 item-comment:2].map { |name| public_entry(name).id }
      expect { run }.to output(%r{\AENTRY=#{first} question, Pat Example, 1 text\(s\) from 2026-12-27T10:00:00Z .*under https://rozetka.com.ua/ua/501/p501/
ENTRY=#{second} review, .*
Nothing is erased yet}).to_stdout
      expect(kept).to include('Is it warm?', 'Good lamp')

      expect { run(ENTRY: second.to_s, CONFIRM: 'yes') }.to output(/\AErased: 1 question/).to_stdout
      expect(kept).to include('Is it warm?')
      expect(kept).not_to include('Good lamp')
    end

    it 'lists the shops for somebody who only has their names' do
      expect { run(CONNECTION: nil) }.to output(/^CONNECTION=#{shop.id} account #{account.id}, rozetka, #{Regexp.escape(shop.name)}$/).to_stdout
    end

    it 'says what is missing, and erases nothing for a name nobody has here' do
      expect { run(CONNECTION: '0') }.to raise_error(SystemExit).and output(/CONNECTION=<number>/).to_stderr
      expect { run(NAME: ' ') }.to raise_error(SystemExit).and output(/NAME='<name>'/).to_stderr
      expect { run(NAME: 'Nobody', CONFIRM: 'yes') }.to raise_error(SystemExit).and output(/Nobody of that name/).to_stderr
    end
  end
end
