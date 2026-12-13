module HtmlHelper
  def format_html(html)
    Loofah::HTML5::DocumentFragment.parse(html).scrub!(AutoLinkScrubber.new).to_html.html_safe
  end

  def rich_text_for_screen(content)
    fragment = Loofah::HTML5::DocumentFragment.parse(content.to_s)

    # A parent with dir=auto ignores descendants with their own direction.
    fragment.css("p, h1, h2, h3, h4, h5, h6, blockquote, ul, ol, figcaption, pre").each do |block|
      block["dir"] = block.name == "pre" ? "ltr" : "auto" unless block.ancestors("[dir]").any?
    end

    fragment.css('action-text-attachment[content-type="application/vnd.actiontext.mention"]').each do |mention|
      mention["dir"] = "auto"
    end

    fragment.to_html.html_safe
  end

  def card_html_title(card)
    return card.title if card.title.blank?

    ERB::Util.html_escape(card.title).gsub(/`([^`]+)`/, '<code>\1</code>').html_safe
  end
end
