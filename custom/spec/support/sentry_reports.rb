# frozen_string_literal: true

# Chatwoot loads Sentry only where SENTRY_DSN is set.
require 'sentry-ruby'

# Requests on an installation that reports to Sentry, set up as Chatwoot sets it
# up (config/initializers/sentry.rb). Nothing is sent: `reports` holds what
# would be, of the errors and of the requests' duration.
RSpec.shared_context 'with reports to Sentry' do
  let(:app) { Sentry::Rack::CaptureExceptions.new(Rails.application) }
  let(:sentry) { Sentry.get_main_hub.current_client.transport }

  before do
    Sentry::Scope.global_event_processors.clear
    # The overlay's own wiring, run again now that Sentry is loaded.
    Rails.application.reloader.prepare!
    Sentry.init do |config|
      config.dsn = 'https://public@sentry.example.com/1'
      config.transport.transport_class = Sentry::DummyTransport
      config.background_worker_threads = 0
      config.auto_session_tracking = false
      config.enabled_patches = []
      config.traces_sample_rate = 1.0
      config.send_default_pii = true
    end
    # An error goes through to Sentry instead of becoming a page of its own.
    allow(Rails.application).to receive(:env_config)
      .and_return(Rails.application.env_config.merge('action_dispatch.show_exceptions' => :none))
  end

  after do
    Sentry.close
    Sentry::Scope.global_event_processors.clear
  end

  def reports
    sentry.events.map(&:to_json_compatible)
  end
end
