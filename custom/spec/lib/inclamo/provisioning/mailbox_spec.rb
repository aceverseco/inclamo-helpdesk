# frozen_string_literal: true

require 'rails_helper'

# Which spellings of an address are one mailbox to website accounts.
RSpec.describe Inclamo::Provisioning::Mailbox do
  def one?(*spellings)
    expect(described_class.same?(*spellings)).to be(described_class.digest(spellings.first) == described_class.digest(spellings.last))
    described_class.same?(*spellings)
  end

  it 'takes what stands after a "+" for a tag, at any mail service' do
    expect(one?('alex@example.test', 'alex+shop@example.test')).to be(true)
    expect(one?('alex@example.test', 'alex+shop+2026@example.test')).to be(true)
    expect(one?('alex@example.test', 'sam+alex@example.test')).to be(false)
    expect(one?('alex@example.test', 'alex+shop@other.test')).to be(false)
  end

  it 'reads a name without its dots at Gmail and nowhere else' do
    %w[gmail.com googlemail.com].each { |domain| expect(one?("alexexample@#{domain}", "a.lex.example+shop@#{domain}")).to be(true) }
    expect(one?('alexexample@example.test', 'alex.example@example.test')).to be(false)
    expect(one?('alexexample@mail.gmail.com', 'alex.example@mail.gmail.com')).to be(false)
  end

  it 'takes googlemail.com for the other name of gmail.com that it is' do
    expect(one?('al.ex.one@gmail.com', 'alexone@googlemail.com')).to be(true)
    expect(one?('alexone@googlemail.com', 'alexone+shop@gmail.com')).to be(true)
    expect(one?('alexone@gmail.com', 'alexone@mail.googlemail.com')).to be(false)
  end

  it 'does not tell capitals and spaces around apart' do
    expect(one?('alex@example.test', ' Alex@Example.TEST ')).to be(true)
  end

  it 'leaves an address that begins with a "+" its name' do
    expect(one?('+one@example.test', '+two@example.test')).to be(false)
  end

  it 'keeps a digest under a key of the installation\'s, and never the address' do
    digest = described_class.digest('alex@example.test')

    expect(digest).to match(/\A\h{64}\z/)
    expect(digest).not_to eq(Digest::SHA256.hexdigest('alex@example.test'))
  end
end
