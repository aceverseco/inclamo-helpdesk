# frozen_string_literal: true

module Inclamo
  module ArticlePreview
    PURPOSE = 'inclamo-article-preview'

    def self.verifier
      Rails.application.message_verifier(PURPOSE)
    end

    def self.token(article)
      verifier.generate({ 'id' => article.id, 'account_id' => article.account_id }, purpose: PURPOSE, expires_in: 5.minutes)
    end

    # What a token is for; nil for one that is none of ours, or none any more.
    def self.proof(token)
      verifier.verified(token, purpose: PURPOSE) if token.is_a?(String)
    end

    # Whether the request is for an article of that help center with a token for
    # the same article: it is let in while the help center is closed
    # (HelpCenterDoor). What is shown is PublicGuard's to decide.
    def self.of?(portal, params)
      named = proof(params[:preview_token])
      named.present? && portal.articles.exists?(slug: params[:article_slug], id: named['id'], account_id: named['account_id'])
    end

    module PublicGuard
      private

      def set_article
        super
        preview = ArticlePreview.proof(params[:preview_token]) == { 'id' => @article.id, 'account_id' => @article.account_id }
        return head :not_found unless @article.published? || preview
        return unless preview

        response.headers['Cache-Control'] = 'private, no-store'
        response.headers['Referrer-Policy'] = 'no-referrer'
        @article.title = @article.draft_title if @article.draft_title.present?
        @article.content = @article.draft_content unless @article.draft_content.nil?
      end
    end
  end
end
