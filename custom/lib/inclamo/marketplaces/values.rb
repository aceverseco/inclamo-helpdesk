# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # What passes between the engine and an adapter: a platform's dialogs and
    # messages in one form. The engine sees nothing else of a platform.
    #
    # A field without a default is always named by the adapter, as nil where the
    # platform does not tell it. Times are in UTC. Ids and markers have at most
    # 255 characters: of a longer one the adapter makes a shorter name, the same
    # each time. Adapter includes this module, so an adapter writes
    # Identity.new(...); elsewhere it is Values::Identity.
    module Values
      FIELD_KINDS = %i[text date].freeze
      THREAD_KINDS = %w[chat order_comments support question review].freeze
      # Those of them that everybody reads.
      PUBLIC_KINDS = %w[question review].freeze
      SUBJECT_TYPES = %w[order product advert ticket].freeze
      # :shop is the shop's side, a person or not; :automatic is known to be no
      # person's; :platform is the marketplace's staff; :system a line of its machine.
      AUTHORS = %i[buyer shop automatic platform system].freeze
      UNIT_KINDS = %i[text files text_with_files].freeze
      DELIVERY_STATES = %i[accepted waiting blocked].freeze

      # A field of the form for a key. The one field of the kind :date is the
      # day the key ends, named credential_expires_on and kept outside the key.
      Field = Data.define(:name, :secret, :required, :kind)

      # A list to read: every `seconds`. An optional one may not exist for a
      # shop. A public one holds texts everybody can read (PublicEntry): it is read
      # page by page (Adapter#public_page), and only where the operator lets it be
      # (Marketplaces.public_texts?). `right` is what the key must be allowed for
      # it, named as in Error::Forbidden.
      Feed = Data.define(:key, :seconds, :optional, :public, :right) do
        def initialize(key:, seconds:, optional: false, public: false, right: nil) = super
      end

      # Whose key it is, as far as the platform tells. `dialogs` are the latest
      # ones it opens, [ThreadSummary] without a marker, where only their names
      # tell whose shop that is (ShopNumber).
      Identity = Data.define(:external_account_id, :name, :expires_at, :dialogs) do
        def initialize(external_account_id:, name:, expires_at:, dialogs: []) = super
      end

      # A country a platform with a sign-in is offered for: "ua", "OLX.ua".
      Country = Data.define(:code, :title)

      # What a sign-in or a renewal gave. `expires_at` is nil where the platform
      # did not say when the token ends.
      Tokens = Data.define(:credentials, :expires_at, :renewal_expires_at) do
        # Never prints a token.
        def inspect
          "#<#{self.class.name} expires_at=#{expires_at.inspect} renewal_expires_at=#{renewal_expires_at.inspect}>"
        end
        alias_method :to_s, :inspect
      end

      # One reading of a feed. Not `complete`: ask again with the new cursor.
      # `problem`: the feed goes on, but a part of it has not come for long; one
      # of MarketplaceConnection::TROUBLES, for the settings page.
      Page = Data.define(:threads, :cursor, :complete, :problem) do
        def initialize(threads:, cursor:, complete:, problem: nil) = super
      end

      # A dialog in a feed. `marker` changes when the dialog does; `messages`
      # may come along or be nil; `account_id` is the shop's number only where
      # the platform itself states it.
      ThreadSummary = Data.define(:site, :kind, :external_id, :marker, :last_message_at, :buyer, :subject, :account_id, :messages)

      # `key` is the buyer's within the connection.
      Buyer = Data.define(:key, :name, :phone, :attributes) do
        # Never prints a name or a phone.
        def inspect
          "#<#{self.class.name} key=#{key.inspect}>"
        end
        alias_method :to_s, :inspect
      end

      # What a dialog is about.
      Subject = Data.define(:type, :id, :title, :url)

      # A dialog's messages, oldest first. `buyer` where the feed does not name one.
      # `short`: the platform counts more messages than when the dialog was last
      # read and does not show all it counts: how many more, or true where that
      # is not known. When fewer of those shown are new here, replies of ours
      # among them, or none where it is not known, that is a trouble: what is
      # shown is filed, and the dialog goes on waiting for the rest.
      Reading = Data.define(:messages, :closed, :buyer, :short) do
        def initialize(messages:, closed:, buyer: nil, short: false) = super
      end

      # `label` is a locale key for a message with no plain text of its own.
      # The author's id and name are for a side that is not the buyer.
      # `unreadable`: the platform's answer about this message makes no sense.
      # It has an id and a place among the others, and nothing else to show.
      # `undated`: the platform does not tell when it was written, and
      # `written_at` is only where it stands among the others.
      RemoteMessage = Data.define(:external_id, :author, :author_id, :author_name, :text, :label, :files, :written_at, :edited_at,
                                  :delivery, :reason, :subject, :unreadable, :undated) do
        def initialize(author_id: nil, author_name: nil, unreadable: false, undated: false, **) = super

        # An answer of the shop: the AI agent stops for it, whoever reads it. It is
        # decided here alone. Where the platform does not say who wrote
        # (Adapter.author_roles?), Authors names the shop's own people first.
        def from_shop?
          author == :shop && !unreadable
        end

        # Never prints what somebody wrote.
        def inspect
          "#<#{self.class.name} external_id=#{external_id.inspect} author=#{author.inspect} written_at=#{written_at.inspect}>"
        end
        alias_method :to_s, :inspect
      end

      # A file at the platform; `ref` is what the adapter opens it by.
      RemoteFile = Data.define(:name, :content_type, :size, :ref)

      # A file of a reply, as the engine gives it to `plan` and `deliver`.
      # `content_type` is what its bytes say, whatever it is called. `open`
      # yields the file; `url` is an https address for a platform that fetches it
      # itself, good for 24 hours without a sign-in, and made only when asked for.
      ReplyFile = Data.define(:name, :content_type, :size, :url, :opener) do
        alias_method :address, :url
        private :address

        def url
          address.respond_to?(:call) ? address.call : address
        end

        def open(&)
          opener.call(&)
        end

        # Whoever has the address has the file, and a name may be a person's.
        def inspect
          "#<#{self.class.name} content_type=#{content_type.inspect} size=#{size.inspect}>"
        end
        alias_method :to_s, :inspect
      end

      # A whole reply fit for the platform (Outgoing), which `plan` cuts into units.
      Reply = Data.define(:text, :files) do
        # Never prints what somebody wrote.
        def inspect
          "#<#{self.class.name} length=#{text.to_s.length} files=#{Array(files).size}>"
        end
        alias_method :to_s, :inspect
      end

      # What leaves for the platform in one call.
      Unit = Data.define(:kind, :text, :files) do
        # The same.
        def inspect
          "#<#{self.class.name} kind=#{kind.inspect} files=#{Array(files).size}>"
        end
        alias_method :to_s, :inspect
      end

      # `external_id` is nil where the platform names none. The author, under whom
      # the platform shows the message, is for one that does not say who is the
      # shop's (Adapter.author_roles?), as far as its answer tells him.
      Delivery = Data.define(:external_id, :state, :reason, :author_id, :author_name) do
        def initialize(external_id:, state:, reason:, author_id: nil, author_name: nil) = super

        # Never prints a name.
        def inspect
          "#<#{self.class.name} external_id=#{external_id.inspect} state=#{state.inspect} reason=#{reason.inspect}>"
        end
        alias_method :to_s, :inspect
      end

      # A page of a public feed, the latest entries first. `last`: none after it
      # has anything that was asked for.
      PublicPage = Data.define(:entries, :last)

      # A question or a review everybody reads, with all that stands under it: its
      # `texts` begin with the buyer's own, and the others follow in their order.
      # `subject` is the product; a review without one is of the shop itself.
      PublicEntry = Data.define(:external_id, :kind, :subject, :texts) do
        def written_at
          texts.first.written_at
        end

        # Whether buyers can see it, and an answer under it.
        def published?
          texts.first.state == :published
        end
      end

      # `author` is 'buyer' or 'shop', `state` :published, :in_review or :blocked,
      # `reason` the platform's own words on a block, `details` what a review has
      # beside its text. Nothing else a platform tells of the author is taken.
      PublicText = Data.define(:external_id, :author, :author_name, :text, :details, :state, :reason, :written_at) do
        # Never prints what somebody wrote, nor who.
        def inspect
          "#<#{self.class.name} external_id=#{external_id.inspect} author=#{author.inspect} state=#{state.inspect}>"
        end
        alias_method :to_s, :inspect
      end
    end
  end
end
