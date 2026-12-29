# frozen_string_literal: true

# Keeps what stands at the end of a one-time address out of every log: the token
# of a staff member's entry (docs/app-admin-entry.md §2) and the secret of the
# link in a sign-up letter (Inclamo::WebsiteSignUp) or in an invitation
# (Inclamo::Invitation). A request for /inclamo/entry/<token> continues as a
# request for /inclamo/entry, with the token in the Rack environment, before the
# request log, the router, Rack::Attack or an error report see its path. Every
# answer of such an address is marked not to be cached and to send no referrer.
# It sits outside every other middleware.
class InclamoSecretPath
  ENTRY = '/inclamo/entry'
  ENTRY_TOKEN = 'inclamo.entry.token'
  SIGN_UP = '/inclamo/sign-up/confirm'
  SIGN_UP_SECRET = 'inclamo.sign_up.secret'
  INVITATION = '/inclamo/invitation'
  INVITATION_SECRET = 'inclamo.invitation.secret'

  KEPT_UNDER = { ENTRY => ENTRY_TOKEN, SIGN_UP => SIGN_UP_SECRET, INVITATION => INVITATION_SECRET }.freeze
  WITH_SECRET = %r{\A(#{Regexp.union(KEPT_UNDER.keys)})/([^/]*)/?\z}
  ANSWER_HEADERS = { 'referrer-policy' => 'no-referrer', 'cache-control' => 'no-store' }.freeze

  def initialize(app)
    @app = app
  end

  def call(env)
    match = WITH_SECRET.match(env['PATH_INFO'].to_s)
    return @app.call(env) unless match || KEPT_UNDER.key?(env['PATH_INFO'])

    if match
      path, secret = match.captures
      env[KEPT_UNDER.fetch(path)] = secret
      env['PATH_INFO'] = path
      %w[REQUEST_URI REQUEST_PATH ORIGINAL_FULLPATH].each { |name| env[name] = path if env.key?(name) }
    end
    status, headers, body = @app.call(env)
    ANSWER_HEADERS.each { |name, value| headers[name] = value }
    [status, headers, body]
  end
end
