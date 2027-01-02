# frozen_string_literal: true

module Inclamo
  module Marketplaces
    class Filing
      # The contact of whoever writes to a shop, known by the platform's number
      # of them and by nothing else: a phone the platform gives is shown with
      # the contact, and never finds, joins or changes another one.
      class OtherSide
        PHONE = 'marketplace_phone'
        MAX_NAME = 255
        # The one contact of a shop for all the people of the platform's who write
        # to it: their number of a buyer.
        SERVICE = 'counterpart'

        # `source_id` is the platform's number; `buyer` a Values::Buyer or nil.
        def initialize(inbox, words, source_id, buyer)
          @inbox = inbox
          @account = inbox.account
          @words = words
          @source_id = source_id.to_s
          @name = clean(buyer&.name)&.first(MAX_NAME)
          @phone = clean(buyer&.phone)
        end

        # The contact's place in the inbox, made with the contact when there is
        # none. The shop's row is locked, so two dialogs of one buyer do not
        # make him twice.
        def contact_inbox!
          found = ContactInbox.find_by(inbox_id: @inbox.id, source_id: @source_id)
          return found.tap { learn!(found.contact) } if found&.contact

          # Its contact is deleted, and it is to follow in a job of Chatwoot's.
          found&.delete
          define_phone if @phone
          contact = @account.contacts.create!(name: @name || @words.nameless, custom_attributes: { PHONE => @phone }.compact)
          ContactInbox.create!(contact: contact, inbox: @inbox, source_id: @source_id)
        end

        # What the platform tells later: a name where we had none, and the phone
        # as it is there now. The one contact of all their people does not stay
        # blocked: that was meant for one dialog, and would hide every other.
        def learn!(contact)
          contact.blocked = false if @source_id == SERVICE
          contact.name = @name if @name && @words.nameless?(contact.name)
          if @phone && contact.custom_attributes.to_h[PHONE] != @phone
            define_phone
            contact.custom_attributes = contact.custom_attributes.to_h.merge(PHONE => @phone)
          end
          # The contact may be one of a merge, with something in it that Chatwoot
          # refuses today: that keeps no message out.
          contact.save if contact.changed?
        end

        private

        def clean(value)
          value.to_s.scrub.delete("\u0000").strip.presence
        end

        # So that the dashboard shows the attribute with a name. A definition the
        # account has under this key is kept as it is.
        def define_phone
          definitions = @account.custom_attribute_definitions
          return if definitions.contact_attribute.exists?(attribute_key: PHONE)

          ActiveRecord::Base.transaction(requires_new: true) do
            definitions.create!(attribute_key: PHONE, attribute_model: :contact_attribute, attribute_display_type: :text,
                                attribute_display_name: @words.phone_attribute)
          end
        rescue ActiveRecord::RecordNotUnique, ActiveRecord::RecordInvalid
          nil # Defined at the same moment by another shop's reading.
        end
      end
    end
  end
end
