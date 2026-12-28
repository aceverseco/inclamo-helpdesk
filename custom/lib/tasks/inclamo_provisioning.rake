# frozen_string_literal: true

namespace :inclamo do
  namespace :provisioning do
    desc 'Tie an account made by hand to its Shopify store: inclamo:provisioning:link[shop_domain,account_id]'
    task :link, [:shop_domain, :account_id] => :environment do |_task, args|
      row = Inclamo::Provisioning.link!(args[:shop_domain], args[:account_id])
      puts "#{row.shop_domain} is linked to account #{row.account_id} (#{row.state})"
    rescue Inclamo::Provisioning::LinkRefused => e
      abort "Not linked: #{e.message}"
    end

    desc "Give storefront inboxes their stores' own domains now, as the daily run does: " \
         'inclamo:provisioning:storefront_address[shop_domain], or without a domain for every active store with a storefront inbox'
    task :storefront_address, [:shop_domain] => :environment do |_task, args|
      report = Inclamo::Provisioning::StorefrontReport.new(args[:shop_domain])
      abort "No account for #{args[:shop_domain]}." if report.rows.empty? && args[:shop_domain].present?

      report.each_line { |line| puts line }
      puts report.total
    end
  end
end
