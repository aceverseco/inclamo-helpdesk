# frozen_string_literal: true

module Inclamo
  module Marketplaces
    module Text
      # Bold and italic taken out of a text the way the bubble in the helpdesk
      # shows it: by CommonMark's rules, which tell a mark from a sign somebody
      # wrote ("5 * 3", "*** SALE ***"). A sign that marks nothing stays.
      #
      # Where the bubble itself loses a sign that is no mark, this is stricter:
      # one inside a word ("width*height"), one in brackets or quotes alone
      # ("(*) while it lasts"), the mouth of a face ("^_^") and a line to write on
      # ("Name: ______") stay.
      module Emphasis
        # The signs of one mark as they were written, and how many of them no
        # other mark has taken.
        Run = Struct.new(:sign, :written, :opens, :closes, :left) do
          # CommonMark's rule of three: "*one**two*" is one italic.
          def fits?(other)
            return true unless (opens && closes) || (other.opens && other.closes)

            ((written + other.written) % 3).positive? || [written, other.written].all? { |signs| (signs % 3).zero? }
          end

          def to_s
            sign * left
          end
        end

        # A run of signs, or the text up to the next one.
        PIECES = { '*' => /\*+|[^*]+/, '*_' => /\*+|_+|[^*_]+/ }.freeze
        PARAGRAPHS = /(\n[ \t\r]*\n)/
        LETTER = /[[:alnum:]]/
        # Also one that Text holds.
        SIGN = /[\p{P}\p{S}\u{10F021}-\u{10F07E}]/
        LONGEST = 3
        AROUND = %w[() [] {} «» "" '' “” „“ „” ‘’].freeze
        FACE = /\A[\^><;-]{2}\z/

        module_function

        # `signs`: those that can be marks, "*" or "*_".
        def remove(text, signs)
          return text unless text.match?(/[#{signs}]/)

          text.split(PARAGRAPHS).map { |paragraph| without_marks(paragraph.scan(PIECES.fetch(signs)), signs) }.join
        end

        # A Run in place of each run of signs that may be a mark.
        def without_marks(pieces, signs)
          pieces = pieces.each_with_index.map do |piece, at|
            next piece unless signs.include?(piece[0])

            run(piece, at.zero? ? nil : pieces[at - 1][-1], pieces[at + 1]&.slice(0)) || piece
          end
          match(pieces.grep(Run))
          pieces.join
        end

        def run(signs, before, after)
          return if signs.size > LONGEST || own_sign?(signs, before.to_s, after.to_s)

          opens = flanks?(after, before) && ')]}'.exclude?(after)
          closes = flanks?(before, after) && '([{'.exclude?(before)
          Run.new(signs[0], signs.size, opens, closes, signs.size) if opens || closes
        end

        def own_sign?(signs, before, after)
          around = before + after
          return true if AROUND.include?(around) || around.match?(FACE)

          before.match?(LETTER) && after.match?(LETTER) && (signs.size == 1 || signs.start_with?('_'))
        end

        # There is a text at this side of the signs, and they belong to it.
        def flanks?(inside, outside)
          return false if blank?(inside)

          !inside.match?(SIGN) || blank?(outside) || outside.match?(SIGN)
        end

        def blank?(sign)
          sign.nil? || sign.match?(/[[:space:]]/)
        end

        # As CommonMark does it: a closing run takes the nearest opening one that
        # fits, and those between them mark nothing. Where a search found none it
        # is not made again, or a long text would take minutes.
        def match(runs)
          open = []
          searched = Hash.new(0)
          runs.each do |run|
            close(run, open, searched) if run.closes
            open << run if run.opens && run.left.positive?
          end
        end

        def close(run, open, searched)
          kind = [run.sign, run.opens, run.written % 3]
          while run.left.positive?
            at = opening(run, open, searched[kind])
            return searched[kind] = open.size unless at

            pair(open[at], run)
            open.slice!((open[at].left.zero? ? at : at + 1)..)
            searched.transform_values! { |from| [from, open.size].min }
          end
        end

        def opening(run, open, from)
          (open.size - 1).downto(from).find { |at| open[at].sign == run.sign && open[at].fits?(run) }
        end

        # Two signs of each are bold, one is italic.
        def pair(*runs)
          used = [*runs.map(&:left), 2].min
          runs.each { |run| run.left -= used }
        end
      end
    end
  end
end
