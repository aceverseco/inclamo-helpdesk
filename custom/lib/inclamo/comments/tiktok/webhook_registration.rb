# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The one address TikTok sends its comment events to ("Subscribe to the comment
      # update event"). TikTok keeps one per app, for every account that authorized
      # it, so it belongs to the installation and not to a store. Looked at every
      # hour and after an account is connected (WebhookJob).
      #
      # - No address: this installation's is registered, for all posts.
      # - This installation's: nothing is sent, unless somebody asked for the events of
      #   some posts only. TikTok keeps such a list when the address is given again, so
      #   the registration is deleted first.
      # - Another one: it stays. Two installations that share an app would take it
      #   from each other every hour; the polls bring the comments meanwhile, and
      #   the section says that new ones do not come at once. The operator removes
      #   the other address, or gives this installation an app of its own.
      #
      # While the platform is off for the installation its own address is removed.
      module WebhookRegistration
        EVENT_TYPE = 'COMMENT'
        # Why events do not come: codes the section has words for.
        ELSEWHERE = 'webhook_elsewhere'
        REFUSED = 'webhook_refused'
        # The address this installation registered, so that it is only taken back
        # where there is one, without asking TikTok every hour.
        MARK = 'INCLAMO_TIKTOK_COMMENTS_WEBHOOK'
        # Holds back who asks again (#ask_again), since the answer is every store's.
        ASKED = 'INCLAMO_TIKTOK_COMMENTS_WEBHOOK_ASKED'

        module_function

        # :registered, :elsewhere, :failed, :removed or :nothing.
        def sync
          return :nothing unless Tiktok.configured?
          return remove unless Comments.enabled?(TIKTOK)
          return :nothing unless Inclamo::CommentAuthorization.live.exists?

          register
        end

        # An administrator has an account checked whose events do not come. Once a
        # minute at most.
        def ask_again
          sync if ::Redis::Alfred.set(ASKED, '1', nx: true, ex: 1.minute.to_i)
        end

        # What TikTok has: { 'callback_url' =>, 'item_list' => }, empty when nothing
        # is registered.
        def registered
          Api.get('business/webhook/list', query: app.merge(event_type: EVENT_TYPE)).slice('callback_url', 'item_list')
        end

        def register
          present = registered
          address = present['callback_url'].presence
          return note(:elsewhere, ELSEWHERE) if address && address != Tiktok.webhook_url

          if present['item_list'].present?
            # The events of the other posts do not come until this is done.
            note(:failed, REFUSED)
            change('delete')
            address = nil
          end
          present = change('update', callback_url: Tiktok.webhook_url) if address.nil?
          ::Redis::Alfred.set(MARK, Tiktok.webhook_url)
          present['item_list'].present? ? note(:failed, REFUSED) : note(:registered)
        rescue Error => e
          Receiving.log(:error, "TikTok's comment events were not asked for: #{e.class.name} code=#{e.code.inspect} trace_id=#{e.trace_id.inspect}")
          # An answer that did not come changes nothing of what was known.
          e.is_a?(Error::Refused) || e.is_a?(Error::Unauthorized) ? note(:failed, REFUSED) : :failed
        end

        def remove
          return :nothing if ::Redis::Alfred.get(MARK).blank?

          change('delete') if registered['callback_url'] == Tiktok.webhook_url
          ::Redis::Alfred.delete(MARK)
          note(:removed)
        rescue Error => e
          Receiving.log(:error, "TikTok's comment events were not turned off: #{e.class.name} code=#{e.code.inspect} trace_id=#{e.trace_id.inspect}")
          :failed
        end

        def change(name, **params)
          Api.post("business/webhook/#{name}", json: app.merge(event_type: EVENT_TYPE, **params))
        end

        def app
          { app_id: Tiktok.app_id, secret: Tiktok.app_secret }
        end

        # Every connected account hears the events, or none does.
        def note(result, error = nil)
          Receiving.log(:error, "TikTok sends comment events to another address than #{Tiktok.webhook_url}") if result == :elsewhere
          heard = result == :registered
          Inclamo::CommentAuthorization.live.find_each do |authorization|
            authorization.update!(webhook_since: heard ? authorization.webhook_since || Time.current : nil)
            authorization.comment_account.update!(
              subscription: subscription_of(heard, error), subscription_error: error, subscription_checked_at: Time.current
            )
          end
          result
        end

        def subscription_of(heard, error)
          return Inclamo::CommentAccount::SUBSCRIBED if heard

          Inclamo::CommentAccount::SUBSCRIPTION_REFUSED if error
        end
        private_class_method :register, :remove, :change, :app, :note, :subscription_of
      end
    end
  end
end
