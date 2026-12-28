# frozen_string_literal: true

require 'rails_helper'
require Rails.root.join('custom/spec/support/meta_comment_stubs')

RSpec.describe Inclamo::Meta::RemoteComment do
  # What the text calls the people it tags, as it will be found again.
  def tagged(text, *tags)
    item = { 'id' => '1001_1', 'created_time' => meta_time(MetaCommentStubs::WRITTEN_AT), 'message' => text,
             'message_tags' => tags.map { |name, offset, length| { 'id' => '5002', 'name' => name, 'offset' => offset, 'length' => length } } }
    described_class.of_facebook(item, '1001').tagged.map { |from, length| text[from, length] }
  end

  describe 'where Facebook’s text has the names of those it tags' do
    it 'is where Meta says' do
      expect(tagged('Bob Example and Carol, look', ['Bob Example', 0, 11], ['Carol Example', 16, 5])).to eq(['Bob Example', 'Carol'])
    end

    it 'is found by the name when Meta counts a picture sign as two characters, or does not say' do
      expect(tagged('😀😀 Bob look', ['Bob Example', 5, 3])).to eq(['Bob'])
      expect(tagged('😀 Bob Example look', ['Bob Example', 3, 11])).to eq(['Bob Example'])
      expect(tagged('Look, Bob Example', ['Bob Example', nil, nil])).to eq(['Bob Example'])
    end

    it 'is what Meta says when the person goes by another name now, and nowhere when the text has none' do
      expect(tagged('Bob Example look', ['Robert', 0, 11])).to eq(['Bob Example'])
      expect(tagged('Look', ['Bob Example', 40, 11])).to eq([])
      expect(tagged('Look')).to eq([])
    end
  end

  it 'keeps the places with the comment, and new ones with a new text' do
    setup = set_up_comments(create_page_inbox(create(:account)))
    offering_comments do
      take_comments(setup, remote_comment('1001_1', text: 'Bob Example look', tagged: [[0, 11]]))
      expect(stored_comment(setup, '1001_1').tagged).to eq([[0, 11]])

      take_comments(setup, remote_comment('1001_1', text: 'Look'))
      expect(stored_comment(setup, '1001_1')).to have_attributes(text: 'Look', tagged: [])
    end
  end
end
