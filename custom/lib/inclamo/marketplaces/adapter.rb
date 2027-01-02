# frozen_string_literal: true

module Inclamo
  module Marketplaces
    # One marketplace as the engine sees it (capability marketplace-connection).
    # The class answers for the platform without the network; an instance does
    # one piece of work with one shop. It knows the platform's paths, fields,
    # errors and time zone, and touches no account, conversation, key row or
    # job: it reads the connection it is given and returns Values.
    #
    # Everything an instance does raises Marketplaces::Error and nothing else.
    # The specs every adapter passes: custom/spec/support/marketplace_adapter_contract.rb.
    class Adapter
      include Values

      PURPOSES = %i[check poll public reply].freeze
      COUNTERPARTS = %i[buyer platform_operator platform_support].freeze

      # --- The platform ---------------------------------------------------

      # Its name in INCLAMO_MARKETPLACES and in the tables.
      def self.key
        raise NotImplementedError
      end

      # Its name for people; the site's own where a platform has several.
      def self.title(_site = nil)
        raise NotImplementedError
      end

      # The same in one language, for where the name stands alone:
      # `inclamo.marketplaces.platforms.<key>.title` where people write it in
      # another way there.
      def self.title_in(locale, site = nil)
        I18n.t("inclamo.marketplaces.platforms.#{key}.title", locale: locale, default: nil) || title(site)
      end

      # The same for a sentence of ours with %{platform} in it: that name where the
      # sentence begins with it. Further on it would need an ending, so there it
      # stays as the platform writes it.
      def self.title_for(sentence, locale, site = nil)
        sentence.start_with?('%{platform}') ? title_in(locale, site) : title(site)
      end

      # Who writes to the shop there: one of COUNTERPARTS.
      def self.counterpart
        raise NotImplementedError
      end

      # The form for a key: [Field].
      def self.credential_fields
        raise NotImplementedError
      end

      # What is read of a shop: [Feed]. The engine asks Marketplaces.feeds, which
      # leaves out the public ones where the operator has not switched them on.
      def self.feeds(_connection)
        raise NotImplementedError
      end

      # Where one key opens several sites: their names (`site` of a dialog), each
      # with a feed of the same key. The settings page then tells of each.
      def self.several_sites
        []
      end

      # Whether the shop may answer this question or review (Inclamo::MarketplaceThread)
      # once and no more.
      def self.answered_once?(_entry)
        false
      end

      # Whether the platform's dialogs are not read from here yet: so it is
      # while the adapter has no `list`. Its lists then wait for a version that
      # reads them.
      def self.reading_not_built?
        instance_method(:list).owner == Adapter
      end

      # Whether questions and reviews everybody reads can be read from here.
      def self.public_texts?
        instance_method(:public_page).owner != Adapter
      end

      # Whether a right comes with the role a key is made for: a key that lacks one
      # cannot be given it, and another key is needed.
      def self.rights_by_role?
        false
      end

      # Whether a message may open a conversation: one of the shop's, or of the
      # side that writes to it. A notice opens none.
      def self.opens_conversation?(message)
        [:shop, counterpart == :buyer ? :buyer : :platform].include?(message.author)
      end

      # Where a list does not tell whether a dialog has something new, its marker
      # changes all the same, so that the dialog is read. The turn such a marker
      # stands for, a larger number for a later one; nil for any other marker.
      def self.turn_of(_marker)
        nil
      end

      # The shop's own number read out of the names of its dialogs, or nil
      # while it is not certain. `known` is the one that was certain before: what
      # it left out is lost to nobody only while another one has to lead clearly.
      def self.own_account(_thread_ids, _known = nil)
        nil
      end

      # Whether the dialog is another shop's, which our people began there; nil
      # where its name does not tell.
      def self.foreign?(_thread_id, _own_account)
        false
      end

      # Whether a dialog's number is one on the whole platform. Then two
      # connections with one dialog are of one shop (ShopNumber).
      def self.thread_ids_unique?
        false
      end

      # Whether the platform says on whose side the author of a message is. Where it
      # does not, every author is given as the side the shop talks to, with his id,
      # and the engine finds out who is the shop's own (Authors).
      def self.author_roles?
        true
      end

      # How many days a key lives at most, or nil where the platform names no
      # number. With one, a day the key cannot end on is refused before the
      # platform is asked (EnteredKey).
      def self.key_days
        nil
      end

      # Whose calendar the day a key ends is of.
      def self.time_zone
        'UTC'
      end

      # How long before a token ends it is renewed, in seconds.
      def self.renew_ahead
        120
      end

      # Whether replies do not leave for the platform from here yet: so it is
      # while the adapter has no `deliver`.
      def self.replies_not_built?
        instance_method(:deliver).owner == Adapter
      end

      # Whether a reply may open a closed dialog again. `deliver` is then asked
      # also for one that is known as closed, and has the last word.
      def self.reopens?
        false
      end

      # Whether a key dies there without use: so it is where the adapter has a
      # `keep_alive`, which the engine then calls.
      def self.key_dies_unused?
        instance_method(:keep_alive).owner != Adapter
      end

      # The channel the AI agent is told.
      def self.channel(_site)
        key
      end

      def self.rules
        raise NotImplementedError
      end

      # The most the platform is asked from one address, or nil where it names no
      # such number and `request` is told the limit of each method.
      def self.requests_per_minute
        raise NotImplementedError
      end

      # When to look at a reply whose fate is :unknown, or that is :waiting for
      # the platform's verdict, in seconds after it left.
      def self.settle_after(_state)
        [15, 45, 120]
      end

      # Whether a shop is connected by signing in at the platform.
      def self.oauth?
        false
      end

      # Whether the installation has all the platform asks of it. A platform
      # with a sign-in asks for an application of the installation.
      def self.configured?
        true
      end

      # What is wrong where it has not, for the operator's log: the end of
      # 'INCLAMO_MARKETPLACES names "olx", ...'.
      def self.missing_setting
        'whose application is not set'
      end

      # [Country] a seller can sign in for: those whose application the
      # installation has. Empty where the platform is one for all countries.
      def self.countries
        []
      end

      # Where the platform is called: the adapter's BASE_URL.
      def self.base_url
        Marketplaces.stand_in_url(key) || self::BASE_URL
      end

      # --- Work with a shop -----------------------------------------------

      def initialize(connection, purpose:)
        raise ArgumentError, "unknown purpose #{purpose.inspect}" unless PURPOSES.include?(purpose)

        @connection = connection
        @purpose = purpose
      end

      # A real reading call with the key: Identity, any field of it may be nil.
      # Nothing need be saved for it.
      def check
        raise NotImplementedError
      end

      # Page: the feed's dialogs since the cursor; without one, as they are now.
      # `feed` is one of `feeds`. The cursor is the adapter's own text, given
      # back as it was. It goes on from there also after a crash, so it says
      # where the next page begins while the listing is not `complete`.
      def list(_feed, cursor:)
        raise NotImplementedError
      end

      # Reading: everything written in the dialog at or after `since`. `thread`
      # is the engine's row of the dialog. Of it only `site`, `kind`,
      # `external_id` and, where it says where to look, `subject_type` are the
      # adapter's concern, and where one call would not tell enough, how far it
      # was read: `seen_marker`, `read_marker`, `conversation_id`, nil while the
      # dialog has no conversation here, `erased_at`, nil unless its buyer was
      # erased, and `failures`, how many tries in a row did not read it whole. A
      # platform that does not show all it has says so (`short`): what is not
      # found there may still be there.
      def read(_thread, since:)
        raise NotImplementedError
      end

      # Yields the file as an IO that ends with the block, and answers what the
      # block does. NotFound, Refused: it will not come. Others may pass.
      def open_file(_remote_file)
        raise NotImplementedError
      end

      # [Unit]: a Reply in the order its parts leave, each by one `deliver`. It
      # is within `rules` already. Refused, with a symbol, is for a rule that
      # only the platform has. Nothing is asked of the platform, and the same
      # reply is always cut in the same way: what has left is known by its place.
      def plan(_reply)
        raise NotImplementedError
      end

      # Delivery of one Unit. Of the thread also `buyer_id` may be needed: the
      # buyer's key, or the dialog's own number where the platform named no buyer.
      # An error whose outcome is unknown says that the platform may have it: then
      # it is looked for and not sent again. After any other error it is certain
      # that nothing left. ThreadClosed, NotFound: the dialog takes no message, or
      # there is none.
      def deliver(_thread, _unit)
        raise NotImplementedError
      end

      # PublicPage `number`, from 1, of a public feed: the entries written at or
      # after `since`, each with what stands under it.
      def public_page(_feed, number:, since:)
        raise NotImplementedError
      end

      # The PublicEntry of that name as the platform shows it now, or nil when it
      # does not show it any more.
      def public_entry(_external_id)
        raise NotImplementedError
      end

      # Delivery of an answer under an entry, for which the engine gives its row: of
      # it `external_id` and `subject_id` are the adapter's concern. The errors are
      # those of `deliver`.
      def answer(_entry, _text)
        raise NotImplementedError
      end

      # How our own message is known when it is read back, given a Unit or a
      # RemoteMessage: a digest of its text with the whitespace squeezed, or of
      # its files' names and sizes. Nil for a message with neither.
      def fingerprint(message)
        text = message.text.to_s.squish
        said = text.presence || Array(message.files).map { |file| [file.name, file.size] }.presence
        Digest::SHA256.hexdigest(said.to_json) if said
      end

      # The smallest call with the key, for one that dies without use: asked for
      # when no list has come for some hours (Poll::UNUSED).
      def keep_alive; end

      # Signing in at the platform, only where `oauth?`: the page the seller is
      # sent to, then Tokens for the code he comes back with, and new Tokens.
      # Unauthorized means that the platform does not take the code, or that the
      # seller's access is over; what is wrong with the installation's
      # application is Forbidden, and never said against the seller.
      def authorize_url(_state)
        raise NotImplementedError
      end

      def exchange(_code)
        raise NotImplementedError
      end

      # Only Marketplaces.with_fresh_token asks for them: it also keeps them.
      def renew
        raise NotImplementedError
      end

      private

      attr_reader :connection, :purpose

      def credential(name)
        connection.credentials.to_h[name]
      end

      # The same for a platform that has one address for all its shops.
      def base_url
        self.class.base_url
      end

      def budget
        Budget.new(self.class, connection, purpose)
      end

      # Http::Answer of one call, or the error its status stands for. Every call
      # of an adapter goes through here, or for a file through #download, and is
      # counted in the Budget. `right` names what the key must be allowed for it,
      # `time_limit` is longer for a call that carries files. `method_limit` is
      # for a platform that limits each of its methods: the name of this one, and
      # how often a minute the platform takes it of a shop.
      def request(method, path, query: {}, headers: {}, body: nil, right: nil, time_limit: Http::TIME_LIMIT, method_limit: nil)
        uri = URI.parse("#{base_url}#{path}")
        uri.query = URI.encode_www_form(query) if query.present?
        budget.spend!
        MethodBudget.new(connection, purpose).spend!(*method_limit) if method_limit
        answer = Http.request(method, uri, headers: headers, body: body, time_limit: time_limit)
        raise budget.heed(error_for(answer, right)) unless answer.success?

        answer
      end

      # Yields a file from the address the platform gave for it, through
      # Chatwoot's guarded fetch: no address inside our network, and no more
      # than the installation takes. The key goes along only where the adapter
      # puts it into `headers`.
      def download(file, headers: {})
        raise Error::NotFound, "#{self.class.key} gave no address of the file" if file.ref.blank?

        budget.spend!
        SafeFetch.fetch(file.ref, headers: headers, validate_content_type: false) do |fetched|
          # The page of an error, or of a sign-in, in place of the file.
          raise Error::InvalidResponse, "#{self.class.key} gave a page, not the file" if fetched.content_type == 'text/html'

          yield fetched.tempfile
        end
      rescue SafeFetch::Error, *Http::UNREADABLE => e
        raise file_error(e), cause: nil
      end

      # The words of these errors name the address: they are left out.
      def file_error(error)
        words = "a file of #{self.class.key} was not fetched"
        case error
        when SafeFetch::FileTooLargeError then Error::Refused.new("#{words}: it is too large", reason: :file_too_large)
        when SafeFetch::HttpError
          status = error.message.to_i
          status >= 500 || status == 429 ? Error::Unavailable.new(words, http_status: status) : Error::NotFound.new(words, http_status: status)
        when SafeFetch::FetchError, *Http::UNREADABLE then Error::Unavailable.new(words)
        else Error::Refused.new("#{words}: its address is not one we follow", reason: :file_address)
        end
      end

      def error_for(answer, right)
        status = answer.status
        message = "#{self.class.key} answered #{status}"
        case status
        when 401 then Error::Unauthorized.new(message, http_status: status)
        when 403 then Error::Forbidden.new(message, right: right, http_status: status)
        when 404 then Error::NotFound.new(message, http_status: status)
        when 429 then Error::Throttled.new(message, retry_after: answer.retry_after, http_status: status)
        when 400..499 then Error::Refused.new(message, http_status: status)
        when 500.. then Error::Unavailable.new(message, http_status: status)
        else Error::InvalidResponse.new(message, http_status: status)
        end
      end
    end
  end
end
