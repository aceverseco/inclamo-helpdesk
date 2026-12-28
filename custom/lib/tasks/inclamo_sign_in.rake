# frozen_string_literal: true

namespace :inclamo do
  namespace :sign_in do
    desc 'What the ways to sign in and to sign up without a password need, each set or missing: inclamo:sign_in:status'
    task status: :environment do
      (Inclamo::GoogleSignIn.status + Inclamo::WebsiteSignUp.status).each { |line| puts line }
    end
  end
end
