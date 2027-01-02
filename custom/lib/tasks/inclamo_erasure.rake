# frozen_string_literal: true

namespace :inclamo do
  namespace :erasure do
    desc 'After a restore from backup, erase again what the erasure journal says was erased: ' \
         'inclamo:erasure:reapply[journal_path] (default: INCLAMO_ERASURE_JOURNAL_PATH)'
    task :reapply, [:journal_path] => :environment do |_task, args|
      path = args[:journal_path].presence || Inclamo::Erasure.journal_path
      abort 'No journal: give its path, or set INCLAMO_ERASURE_JOURNAL_PATH.' unless path
      abort "No journal at #{path}." unless File.file?(path)

      started = Inclamo::Erasure::Reapply.new(path).call
      if started.empty?
        puts 'Nothing to erase again.'
        next
      end

      # Chatwoot leaves part of an account's deletion to the background
      # workers: wait for them for a while, then say what is left to them.
      wait = Integer(ENV.fetch('WAIT', '600'), 10, exception: false) || 600
      deadline = Time.current + wait
      stores, shoppers = started.partition { |one| one.line['kind'] == 'store' }
      records = stores.map(&:record)
      sleep 5 until records.all? { |record| record.reload.state == 'erased' } || Time.current > deadline

      stores.each do |one|
        line = one.line
        state = one.record.reload.state == 'erased' ? 'erased again' : 'still being erased by the background workers (the record says erasing)'
        puts "Store #{line['shop_domain']}, account #{line['account_id']} (erased #{line['completed_at']}): #{state}"
      end
      # A shopper's contacts are deleted at once; their conversations go in
      # the background workers' jobs.
      shoppers.each do |one|
        line = one.line
        ticket = one.record ? ', its ticket finished again' : ''
        puts "Shopper of store #{line['shop_domain']}, account #{line['account_id']}, request #{line['request_id']} " \
             "(erased #{line['completed_at']}): #{one.erased} contact(s) erased again#{ticket}"
      end
    end

    desc "Delete the helpdesk's copy of what one person wrote under the stores' posts. " \
         "Find them: LINK='<comment or post>' NAME='<name or username>'; then erase: THREAD=<number> CONFIRM=yes"
    task commenter: :environment do
      commenter = Inclamo::Erasure::Commenter
      if ENV['THREAD'].present?
        thread = Inclamo::MetaCommentThread.find_by(id: ENV['THREAD']) || abort('No such thread.')
        abort 'Add CONFIRM=yes: this cannot be undone.' unless ENV['CONFIRM'] == 'yes'

        puts "Erased: #{commenter.erase(thread)} thread(s). The comments themselves are still on Facebook or Instagram."
        next
      end

      found = commenter.find(link: ENV.fetch('LINK', nil), name: ENV.fetch('NAME', nil)).to_a
      abort 'Nobody found. Give the link to the comment, or the name with or without the link to the post.' if found.empty?

      found.each do |one|
        times = one.comments.reject(&:store?).filter_map(&:written_at).minmax.map { |time| time&.utc&.iso8601 }
        puts "THREAD=#{one.id} account #{one.account_id}, #{one.source.network}, #{one.author_name || 'name not shown'}, " \
             "comments from #{times.first} to #{times.last}, under #{one.post.permalink}"
      end
    end

    desc "Delete the helpdesk's copy of the public questions and reviews one buyer wrote on a marketplace. " \
         "Without anything it lists the shops. Find them: CONNECTION=<number of the shop> NAME='<name>'; " \
         'then erase: the same with CONFIRM=yes, and with ENTRY=<number> for one of several people of that name'
    task marketplace_author: :environment do
      if ENV['CONNECTION'].blank?
        shops = Inclamo::Erasure::MarketplaceAuthor.shops
        abort 'No shop has public questions or reviews here.' if shops.empty?
        shops.each { |shop| puts "CONNECTION=#{shop.id} account #{shop.account_id}, #{shop.platform}, #{shop.name}" }
        next
      end

      shop = Inclamo::MarketplaceConnection.find_by(id: ENV.fetch('CONNECTION', nil)) || abort('No such shop. Give its number: CONNECTION=<number>.')
      name = ENV.fetch('NAME', nil).presence || abort("Give the name as the page shows it: NAME='<name>'.")
      author = Inclamo::Erasure::MarketplaceAuthor.new(shop, name: name, entry: ENV['ENTRY'].presence)

      found = author.find
      abort 'Nobody of that name has written here.' if found.empty?
      if ENV['CONFIRM'] == 'yes'
        puts "Erased: #{author.erase} question(s) or review(s). They are still on the marketplace itself."
        next
      end

      found.each do |one|
        times = [one.texts.first, one.texts.last].map { |text| text.written_at.utc.iso8601 }
        puts "ENTRY=#{one.entry.id} #{one.entry.kind}, #{one.texts.first.author_name}, #{one.texts.size} text(s) " \
             "from #{times.first} to #{times.last}#{", under #{one.entry.subject_url || one.entry.subject_title}" if one.entry.subject_type}"
      end
      puts 'Nothing is erased yet. Add CONFIRM=yes, and ENTRY=<number> for one of them: this cannot be undone.'
    end
  end
end
