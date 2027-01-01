# frozen_string_literal: true

# What the link in the letter to a new e-mail address opens in a browser where
# the person who asked for it is not signed in (Inclamo::ChangedAddress): what
# they do if it was them, and that nothing changes if it was not. It asks
# nothing, changes nothing and does not say whose user it is.
class Inclamo::ChangedAddressController < ActionController::Base
  layout false

  def show
    # The page's own address ends with the letter's token.
    response.headers['Cache-Control'] = 'no-store'
    response.headers['Referrer-Policy'] = 'no-referrer'
    language = Inclamo::WebsiteSignUp::Language.of(nil, request.headers['Accept-Language'])
    I18n.with_locale(language) { render 'inclamo/changed_address/show', formats: [:html], locals: { language: language } }
  end
end
