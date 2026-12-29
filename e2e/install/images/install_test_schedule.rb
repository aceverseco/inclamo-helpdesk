# frozen_string_literal: true

# A scheduled job of the broken release alone (broken.Dockerfile), written as
# the overlay writes its own.
Rails.application.reloader.to_prepare do
  next unless Sidekiq.server?

  Sidekiq::Cron::Job.create(name: 'inclamo_install_test_job', cron: '* * * * *', class: 'Inclamo::InstallTestJob', queue: 'scheduled_jobs')
end
