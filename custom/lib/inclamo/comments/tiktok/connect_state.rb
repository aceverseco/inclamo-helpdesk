# frozen_string_literal: true

module Inclamo
  module Comments
    module Tiktok
      # The `state` of a TikTok account's authorization: signed, single use and
      # bound to the browser that pressed Connect (Inclamo::ConnectState).
      module ConnectState
        STATE = Inclamo::ConnectState.new(purpose: 'inclamo tiktok comments connect state', key: 'INCLAMO_TIKTOK_COMMENTS_STATE::%<digest>s',
                                          cookie: 'inclamo_tiktok_comments_connect', cookie_path: CALLBACK_PATH.chomp('/'))
      end
    end
  end
end
