# frozen_string_literal: true

require 'rails_helper'

# The language of a code block, in an article and in a message.
RSpec.describe Inclamo::CodeLanguage do
  def drawn(markdown)
    renderer = -> { ChatwootMarkdownRenderer.new(markdown) }
    [renderer.call.render_article, renderer.call.render_message].map(&:to_s)
  end

  it 'is drawn as text, whatever its characters are' do
    expect(drawn("```a\"b<c>&d\nx\n```")).to all(eq(%(<pre><code class="language-a&quot;b&lt;c&gt;&amp;d">x\n</code></pre>\n)))
    expect(drawn("~~~a&quot;b&lt;c\nx\n~~~")).to all(eq(%(<pre><code class="language-a&quot;b&lt;c">x\n</code></pre>\n)))
  end

  it 'names the class of the block as before' do
    expect(drawn("```ruby title\nx < 1\n```")).to all(eq(%(<pre><code class="language-ruby">x &lt; 1\n</code></pre>\n)))
    expect(drawn("```\nx\n```\n\n    y")).to all(eq("<pre><code>x\n</code></pre>\n<pre><code>y\n</code></pre>\n"))
  end
end
