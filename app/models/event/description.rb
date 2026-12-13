class Event::Description
  include ActionView::Helpers::TagHelper
  include ERB::Util

  attr_reader :event, :user

  def initialize(event, user)
    @event = event
    @user = user
  end

  def to_html
    to_sentence(creator_tag, card_title_tag) { |value| tag.bdi(value) }.html_safe
  end

  def to_plain_text
    to_sentence(creator_name, quoted(card.title)).html_safe
  end

  private
    def to_sentence(creator, card_title, &format)
      if event.action.comment_created?
        comment_sentence(creator, card_title)
      else
        action_sentence(creator, card_title, &(format || method(:h)))
      end
    end

    def creator_tag
      tag.span data: { creator_id: event.creator.id } do
        tag.span("You", data: { only_visible_to_you: true }) +
        tag.span(tag.bdi(event.creator.name), data: { only_visible_to_others: true })
      end
    end

    def card_title_tag
      tag.span tag.bdi(card.title), class: "txt-underline"
    end

    def creator_name
      h event.creator.name
    end

    def quoted(text)
      h %("#{text}")
    end

    def card
      @card ||= event.action.comment_created? ? event.eventable.card : event.eventable
    end

    def comment_sentence(creator, card_title)
      "#{creator} commented on #{card_title}"
    end

    def action_sentence(creator, card_title, &format)
      case event.action
      when "card_assigned"
        if event.assignees.include?(user)
          "#{creator} will handle #{card_title}"
        else
          "#{creator} assigned #{assignee_names(&format)} to #{card_title}"
        end
      when "card_unassigned"
        names = event.assignees.include?(user) ? "yourself" : assignee_names(&format)
        "#{creator} unassigned #{names} from #{card_title}"
      when "card_published"
        "#{creator} added #{card_title}"
      when "card_closed"
        %(#{creator} moved #{card_title} to "Done")
      when "card_reopened"
        "#{creator} reopened #{card_title}"
      when "card_postponed"
        %(#{creator} moved #{card_title} to "Not Now")
      when "card_auto_postponed"
        %(#{card_title} moved to "Not Now" due to inactivity)
      when "card_resumed"
        "#{creator} resumed #{card_title}"
      when "card_title_changed"
        %(#{creator} renamed #{card_title} (was: "#{yield old_title}"))
      when "card_board_changed", "card_collection_changed"
        %(#{creator} moved #{card_title} to "#{yield new_location}")
      when "card_triaged"
        %(#{creator} moved #{card_title} to "#{yield column}")
      when "card_sent_back_to_triage"
        %(#{creator} moved #{card_title} back to "Maybe?")
      end
    end

    def assignee_names(&format)
      event.assignees.pluck(:name).map(&format).to_sentence
    end

    def old_title
      event.particulars.dig("particulars", "old_title")
    end

    def new_location
      event.particulars.dig("particulars", "new_board") || event.particulars.dig("particulars", "new_collection")
    end

    def column
      event.particulars.dig("particulars", "column")
    end
end
