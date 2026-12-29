# frozen_string_literal: true

module Inclamo
  module WebsiteSignUp
    # What a person who signs up by e-mail gave on the page: the e-mail, the
    # website and the language, and when they asked. Kept in Redis and forgotten
    # LIFETIME after that; nothing of it is in the database, so nobody is a user
    # before the letter was opened. The terms they ticked are not kept: anybody
    # can ask for a letter to another's mailbox, and its owner accepts them on the
    # page the link opens (Confirmation).
    #
    # First it waits for the letter under a name of its own, which is all the
    # job is given (LetterJob). The job then makes the link: 256 random bits
    # that say nothing about the person. The registration is kept under a digest
    # of them, so whoever reads Redis has no link. A letter sent again has a new
    # link, and both work. Of a used link only that and the language are kept, for
    # as long: its owner has an account and is led to sign in.
    class Registration
      LIFETIME = 24.hours
      WAITING = 'INCLAMO_SIGN_UP_LETTER::%<name>s'
      LINKED = 'INCLAMO_SIGN_UP_LINK::%<digest>s'
      USED = 'used'
      SECRET = /\A[A-Za-z0-9_-]{43}\z/
      FIELDS = %w[email website language asked_at].freeze

      attr_reader(*FIELDS)

      class << self
        # `given` is what the form carries on (Form#carried); the name of what
        # waits for its letter.
        def ask(email, given)
          registration = new({ 'email' => email, 'asked_at' => Time.current.iso8601 }.merge(given.stringify_keys))
          SecureRandom.uuid.tap { |name| registration.keep(format(WAITING, name: name)) }
        end

        def waiting(name)
          read(format(WAITING, name: name))
        end

        # The letter is sent, or will not be.
        def done_waiting(name)
          ::Redis::Alfred.delete(format(WAITING, name: name))
        end

        # The registration a link was made for; nil for a link that is unknown,
        # used or too old.
        def of_link(secret)
          read(linked(secret)) if SECRET.match?(secret.to_s)
        end

        def use_up(secret)
          registration = of_link(secret)
          ::Redis::Alfred.set(linked(secret), "#{USED} #{registration.language}", ex: registration.seconds_left) if registration
        end

        def language_of_used(secret)
          ::Redis::Alfred.get(linked(secret)).to_s.split.second
        end

        # Why there is none for a link.
        def missing(secret)
          SECRET.match?(secret.to_s) && ::Redis::Alfred.get(linked(secret)).to_s.start_with?(USED) ? :link_used : :link_too_old
        end

        def linked(secret)
          format(LINKED, digest: Digest::SHA256.hexdigest(secret.to_s))
        end

        private

        def read(key)
          raw = ::Redis::Alfred.get(key)
          registration = new(JSON.parse(raw)) if raw && !raw.start_with?(USED)
          registration if registration&.seconds_left&.positive?
        end
      end

      def initialize(fields)
        FIELDS.each { |name| instance_variable_set(:"@#{name}", fields.fetch(name)) }
      end

      # Whether a user has confirmed the e-mail by now. Such a person has a name
      # and a password, or another way in, and is asked for neither.
      def user?
        User.from_email(email)&.confirmed? || false
      end

      # A link to it, by its secret, for as long as the registration still has.
      def link
        SecureRandom.urlsafe_base64(32).tap { |secret| keep(self.class.linked(secret)) }
      end

      def keep(key)
        ::Redis::Alfred.set(key, FIELDS.index_with { |name| public_send(name) }.to_json, ex: [seconds_left, 1].max)
      end

      def seconds_left
        (Time.zone.parse(asked_at) + LIFETIME - Time.current).ceil
      end
    end
  end
end
