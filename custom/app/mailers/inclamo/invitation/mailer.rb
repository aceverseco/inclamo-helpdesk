# frozen_string_literal: true

# The letter of Inclamo::Invitation::LetterJob. It goes to whomever an
# administrator names, from the operator's own address, so it holds no words that
# administrator can write: neither the account's name nor their own, which the
# page shows. It names their e-mail address, and of an address made to be read as
# a message only the part that is none.
class Inclamo::Invitation::Mailer < Inclamo::WebsiteSignUp::Mailer
  TEXTS = 'inclamo.invitation.letters'

  # At most so many words, by what stands between them, and characters.
  NAME = { shape: /\A[a-z0-9]+(?:[._+-][a-z0-9]+){0,2}\z/i, length: 30 }.freeze
  DOMAIN = { shape: /\A[a-z0-9]+(?:[.-][a-z0-9]+){1,3}\z/i, length: 40 }.freeze

  def invitation(invitation)
    letter(:invitation, invitation.user.email, invitation.language, invitation.link, inviter: address_of(invitation.inviter))
  end

  private

  def address_of(inviter)
    name, _at, domain = inviter.email.rpartition('@')
    [plain(name, NAME), plain(domain, DOMAIN)].join('@')
  end

  def plain(part, rule)
    part.length <= rule[:length] && rule[:shape].match?(part) ? part : '…'
  end
end
