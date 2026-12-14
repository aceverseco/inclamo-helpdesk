# frozen_string_literal: true

module Inclamo
  module Ai
    module Calls
      # One message in the account's Slack channel for each call filed for the
      # first time, so the team sees calls where it already sees the website's
      # chats. Chatwoot's Slack integration posts nothing for a call: the turns
      # are written without callbacks (FileCall), and the record, the one
      # message with an event, is an outgoing note, which Chatwoot does not
      # post while the conversation has no Slack thread
      # (lib/integrations/slack/send_on_slack_service.rb, invalid_message?).
      #
      # Off unless INCLAMO_CALL_SLACK_ACCOUNTS names the account (account ids,
      # separated by commas) and the account's Slack integration is on with a
      # channel chosen. The message goes to that channel with the
      # integration's own token, as Chatwoot's messages do.
      #
      # The message opens the conversation's Slack thread, as the first
      # message of a chat does: its `ts` becomes the conversation's
      # `identifier`, unless the conversation has a thread already, in which
      # case the message goes into that thread. Chatwoot then posts the
      # conversation's later messages (a status change, an assignment, a note
      # of the team) in that thread, and adds a reply there to the
      # conversation as Chatwoot does for a chat: as a private note when it
      # starts with "note:", and nothing at all when the integration is set to
      # "Alerts only" (Integrations::Slack::SendOnSlackService,
      # IncomingMessageBuilder). The record is posted only here: its note is
      # marked at filing (RECORD_MARK), so Chatwoot never posts it whole.
      #
      # The message never holds a phone number, an email address, the turns
      # or a link the call carries: the record and the name are posted with
      # every link, every email address and every run of seven or more digits
      # removed (docs/ai-connector-calls.md, "Slack"). A record may end with a
      # link to the call's transcript and recording, which Slack would show.
      module SlackThread
        SETTING = 'INCLAMO_CALL_SLACK_ACCOUNTS'
        # The Slack mark of the record's note, set when the call is filed with
        # the message on: Chatwoot posts no message that carries a Slack mark
        # (send_on_slack_service.rb, perform), so the record, numbers and all,
        # does not follow the message into the thread.
        RECORD_MARK = 'inclamo-call-record'
        # Slack took nothing because of its rate limit (HTTP 429, or the error
        # `ratelimited`): the job tries the message again after the wait Slack
        # names, at least a second and at most MAX_WAIT, or DEFAULT_WAIT when
        # Slack names none.
        Later = Data.define(:seconds)
        MAX_WAIT = 300
        DEFAULT_WAIT = 30
        # How long the client waits for Slack, in seconds: to connect, then
        # for its answer. Shorter together than the job's hold on Chatwoot's
        # lock (CallSlackThreadJob::LOCK_TTL). A later answer is an error like
        # any other: the message may be posted, so it is not tried again.
        OPEN_TIMEOUT = 5
        TIMEOUT = 10
        SUMMARY_LIMIT = 3_000
        NUMBER_PLACEHOLDER = '[number removed]'
        EMAIL_PLACEHOLDER = '[email removed]'
        LINK_PLACEHOLDER = '[link removed]'
        # Seven or more digits, with a + or a bracket before them and up to
        # three spaces (of any width), tabs, dashes (of any length, or the
        # minus sign), dots, slashes or brackets between them: a phone number
        # however it is written. Not across a line break.
        NUMBER = %r{[+(]?(?<!\d)\d(?:[\p{Zs}\t\p{Pd}\u2212./()]{0,3}\d){6,}(?!\d)}
        # A date of this century or the last, with the hour after it, is not a
        # number to remove: the year first, or the day and the month in either
        # order with the year after them.
        DATE = %r{
          \A(?:
            (?<iso_year>(?:19|20)\d{2})[\p{Pd}\u2212](?<iso_month>\d{1,2})[\p{Pd}\u2212](?<iso_day>\d{1,2})
            |(?<first>\d{1,2})[./\p{Pd}\u2212](?<second>\d{1,2})[./\p{Pd}\u2212](?:(?:19|20)\d{2}|\d{2})
          )(?:\p{Zs}(?<hour>\d{1,2}))?\z
        }x
        EMAIL = /[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+/
        # What Slack shows as a link: an address with a scheme, one from www.,
        # or a host with a path. A bare domain, such as a site's name, stays.
        LINK = %r{\b[a-z][a-z0-9+.-]*://\S+|\bwww\.\S+|\b(?:[a-z0-9-]+\.)+[a-z]{2,}/\S*}i
        # An email address or a link, whichever starts first: an address inside
        # a link goes with the link, and a link-like host after an @ with the address.
        EMAIL_OR_LINK = /(?<email>#{EMAIL.source})|(?<link>#{LINK.source})/i
        # Punctuation after a link ends the sentence, not the link.
        TRAILING = /[.,;:!?)\]]+\z/
        WORD = /\A[a-z0-9_]{1,50}\z/
        # The names a contact gets when the call did not give one (ContactRule).
        NAMELESS = %w[unknown_caller website_visitor].freeze
        # How a call finds its contact when the filing makes the contact, with
        # the call's own name (ContactRule). A contact found by its number or
        # email keeps the name it had, which is not a name the call gave.
        NEW_CONTACT = %w[created anonymous ambiguous].freeze

        module_function

        def enabled?(account)
          ENV.fetch(SETTING, '').split(',').map(&:strip).include?(account.id.to_s)
        end

        # The account's Slack integration, when it is on with a channel chosen.
        # It is an account hook, one per account (config/integration/apps.yml).
        def hook(account)
          found = account.hooks.enabled.find_by(app_id: 'slack')
          found if found && found.reference_id.present? && found.access_token.present?
        end

        # Queues the message of a call just filed. Never raises: the call is
        # filed whatever happens here.
        def announce(conversation)
          account = conversation.account
          return unless enabled?(account) && hook(account)

          Inclamo::CallSlackThreadJob.perform_later(conversation.id)
        rescue StandardError => e
          Rails.logger.warn("[inclamo] call conversation #{conversation.id}: no Slack message queued: #{e.class.name}")
        end

        # Posts the message once. Answers whether Slack took it, or Later when
        # Slack limited the rate. The setting and the integration are read
        # again: either may have changed since the call was filed.
        def post(conversation)
          account = conversation.account
          integration = enabled?(account) && hook(account)
          key = Inclamo::CallConversation.find_by(account_id: account.id, conversation_id: conversation.id)
          return false unless integration && key && claim(key)

          send_message(integration, conversation, key)
        end

        def send_message(integration, conversation, key)
          thread = Conversation.where(id: conversation.id).pick(:identifier).presence
          answer = deliver(integration, conversation, thread)
        rescue StandardError => e
          # The class only: Slack's answer may repeat the message.
          release(key)
          return later(conversation, e) if limited?(e)

          Rails.logger.warn("[inclamo] call conversation #{conversation.id}: not posted to Slack: #{e.class.name}")
          false
        else
          # Slack took the message: the mark stays whatever happens next.
          follow(conversation, answer['ts']) unless thread
          Rails.logger.info("[inclamo] call conversation #{conversation.id}: posted to Slack")
          true
        end

        def deliver(integration, conversation, thread)
          options = { channel: integration.reference_id, text: text(conversation), unfurl_links: false, unfurl_media: false }
          options[:thread_ts] = thread if thread
          client = Slack::Web::Client.new(token: integration.access_token, open_timeout: OPEN_TIMEOUT, timeout: TIMEOUT)
          client.chat_postMessage(**options)
        end

        # Only these answers say that Slack posted nothing, so only they let
        # the message be tried again: after a timeout or another error the
        # message may be in the channel already.
        def limited?(error)
          error.is_a?(Slack::Web::Api::Errors::TooManyRequestsError) || error.is_a?(Slack::Web::Api::Errors::Ratelimited)
        end

        def later(conversation, error)
          named = error.respond_to?(:retry_after) ? error.retry_after : error.try(:response)&.headers&.[]('retry-after').to_i
          wait = named.to_i.positive? ? named.to_i.clamp(1, MAX_WAIT) : DEFAULT_WAIT
          Rails.logger.warn("[inclamo] call conversation #{conversation.id}: not posted to Slack yet: #{error.class.name}, to be tried in #{wait} s")
          Later.new(seconds: wait)
        end

        # The message opens the conversation's thread, as Chatwoot's first
        # message of a chat does (send_on_slack_service.rb,
        # update_reference_id). Only an empty identifier is set.
        # A thread that cannot be kept leaves the message in Slack as it is.
        def follow(conversation, thread_ts)
          return if thread_ts.blank?

          unthreaded = Conversation.where(id: conversation.id, identifier: [nil, ''])
          unthreaded.update_all(identifier: thread_ts.to_s) # rubocop:disable Rails/SkipsModelValidations
        rescue StandardError => e
          Rails.logger.warn("[inclamo] call conversation #{conversation.id}: posted to Slack, " \
                            "but its thread was not kept: #{e.class.name}")
        end

        # Only an empty mark lets one job through.
        def claim(key)
          unmarked = Inclamo::CallConversation.where(id: key.id, slack_posted_at: nil)
          unmarked.update_all(slack_posted_at: Time.current) == 1 # rubocop:disable Rails/SkipsModelValidations
        end

        def release(key)
          Inclamo::CallConversation.where(id: key.id).update_all(slack_posted_at: nil) # rubocop:disable Rails/SkipsModelValidations
        end

        # The message, in Slack's mrkdwn. Every value is escaped, so nothing a
        # call carries can mention a channel or make a link.
        def text(conversation)
          known = known_numbers(conversation)
          lines = [headline(conversation)]
          name = caller_name(conversation, known)
          lines << "#{say('name')}: #{escape(name)}" if name
          summary = summary_of(conversation, known)
          lines.push('', escape(summary)) if summary
          lines.push('', link(conversation))
          lines.join("\n")
        end

        def headline(conversation)
          attributes = conversation.custom_attributes || {}
          entry = words('entries', attributes['inclamo_call_entry'])
          [
            entry && "*#{escape(scrub(entry))}*",
            escape(scrub(conversation.inbox.name.to_s)),
            duration(attributes['inclamo_call_duration']),
            words('outcomes', attributes['inclamo_call_outcome'])&.then { |outcome| escape(scrub(outcome)) }
          ].compact.reject(&:empty?).join(' · ')
        end

        # The words the call card uses; a value the helpdesk has no words for
        # is shown as it is.
        def words(group, value)
          value = value.to_s
          return if value.empty?
          return value unless WORD.match?(value)

          say("#{group}.#{value}", default: value)
        end

        # Two units at most, as the call card shows it: "3 min 12 s".
        def duration(value)
          seconds = Integer(value.to_s, 10, exception: false)
          return if seconds.nil? || seconds.negative?
          return say('duration.seconds', count: 0) if seconds.zero?

          parts = [['days', seconds / 86_400], ['hours', (seconds % 86_400) / 3_600], ['minutes', (seconds % 3_600) / 60], ['seconds', seconds % 60]]
          first = parts.index { |(_unit, count)| count.positive? }
          parts[first, 2].select { |(_unit, count)| count.positive? }.map { |(unit, count)| say("duration.#{unit}", count: count) }.join(' ')
        end

        # The name the call gave: the name of the contact this filing made,
        # unless it is the name of a caller without one or holds nothing but
        # a number, an email or a link.
        def caller_name(conversation, known = [])
          return unless NEW_CONTACT.include?(found_by(conversation))

          name = conversation.contact&.name.to_s.strip
          return if name.empty? || nameless?(name)

          name = scrub(name, known)
          rest = [NUMBER_PLACEHOLDER, EMAIL_PLACEHOLDER, LINK_PLACEHOLDER].reduce(name) { |left, placeholder| left.gsub(placeholder, '') }
          name unless rest.strip.empty?
        end

        # How the call found its contact, from the call's key.
        def found_by(conversation)
          Inclamo::CallConversation.where(account_id: conversation.account_id, conversation_id: conversation.id).pick(:matched_by)
        end

        def nameless?(name)
          NAMELESS.any? { |key| name == I18n.t("inclamo.ai_calls.#{key}", locale: :en) || name == I18n.t("inclamo.ai_calls.#{key}") }
        end

        # The record of the call: the first private note of the AI agent.
        def summary_of(conversation, known = [])
          note = conversation.messages.where(private: true, sender_type: 'AgentBot').order(:created_at, :id).first
          summary = scrub(note&.content.to_s, known).strip
          return if summary.empty?

          summary.length > SUMMARY_LIMIT ? "#{summary[0, SUMMARY_LIMIT - 1]}…" : summary
        end

        def link(conversation)
          base = ENV.fetch('FRONTEND_URL', '').to_s.strip.chomp('/')
          return say('conversation', number: conversation.display_id) if base.empty?

          "<#{base}/app/accounts/#{conversation.account_id}/conversations/#{conversation.display_id}|#{say('open')}>"
        end

        # The last seven digits of the call's own numbers, the caller's and
        # the shop's line (the call's attributes): a run of digits that ends
        # with them is removed even when it reads as a date.
        def known_numbers(conversation)
          attributes = conversation.custom_attributes || {}
          attributes.values_at('inclamo_call_caller', 'inclamo_call_line').filter_map do |number|
            digits = number.to_s.gsub(/\D/, '')
            digits[-7..] if digits.length >= 7
          end
        end

        # Every link and every email address, then every run of seven or more
        # digits that is not a date, or that ends with a number of the call.
        def scrub(text, known = [])
          without_links = text.to_s.gsub(EMAIL_OR_LINK) do |found|
            next EMAIL_PLACEHOLDER if Regexp.last_match[:email]

            "#{LINK_PLACEHOLDER}#{found[TRAILING]}"
          end
          without_links.gsub(NUMBER) { |run| keep?(run, known) ? run : NUMBER_PLACEHOLDER }
        end

        def keep?(run, known)
          digits = run.gsub(/\D/, '')
          date?(run) && known.none? { |tail| digits.end_with?(tail) }
        end

        def date?(run)
          match = DATE.match(run)
          return false unless match && (match[:hour].nil? || match[:hour].to_i <= 23)
          return day_and_month?(match[:iso_day], match[:iso_month]) if match[:iso_year]

          day_and_month?(match[:first], match[:second]) || day_and_month?(match[:second], match[:first])
        end

        def day_and_month?(day, month)
          day.to_i.between?(1, 31) && month.to_i.between?(1, 12)
        end

        def escape(text)
          text.to_s.gsub('&', '&amp;').gsub('<', '&lt;').gsub('>', '&gt;')
        end

        def say(key, **options)
          I18n.t("inclamo.ai_calls.slack.#{key}", locale: :en, **options)
        end
      end
    end
  end
end
