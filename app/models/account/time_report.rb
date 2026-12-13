require "csv"

class Account::TimeReport
  CAIRO = ActiveSupport::TimeZone["Africa/Cairo"]

  attr_reader :entries

  def self.duration(seconds)
    format("%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60)
  end

  def initialize(account, viewer:, from:, to:, user_id: nil, board_id: nil)
    @viewer = viewer
    range = from.in_time_zone(CAIRO)...(to + 1).in_time_zone(CAIRO)
    @entries = TimeEntry.where(account: account, started_at: range).preload(:user, card: :board).order(:started_at, :id)
    @entries = @entries.where(user_id: user_id) if user_id
    @entries = @entries.where(card: account.cards.where(board_id: board_id)) if board_id
  end

  def completed
    @completed ||= entries.reject(&:running?)
  end

  def total_seconds
    completed.sum(&:seconds)
  end

  def by_person
    completed.group_by(&:user).transform_values { |times| times.sum(&:seconds) }
  end

  def by_card
    completed.group_by(&:card).transform_values { |times| times.sum(&:seconds) }
  end

  def by_board
    completed.group_by { |entry| entry.card.board }.transform_values { |times| times.sum(&:seconds) }
  end

  def title(card, numbered: false)
    if @viewer.owner? || accessible_board_ids.include?(card.board_id)
      numbered ? "##{card.number} #{card.title}" : card.title
    else
      "Private card ##{card.number}"
    end
  end

  def to_csv
    CSV.generate(+"\uFEFF", row_sep: "\r\n") do |csv|
      csv << [ "Date (Cairo)", "Board", "Card number", "Card title", "Person", "Start (Cairo)", "End (Cairo)", "Seconds", "h:mm:ss", "Flagged" ]
      completed.each do |entry|
        start = entry.started_at.in_time_zone(CAIRO)
        csv << [ start.to_date.iso8601, csv_text(entry.card.board.name), entry.card.number, csv_text(title(entry.card)),
          csv_text(entry.user.name), start.strftime("%F %T"), entry.ended_at.in_time_zone(CAIRO).strftime("%F %T"),
          entry.seconds, self.class.duration(entry.seconds), entry.auto_paused? ? "Yes" : "No" ]
      end
    end
  end

  private
    def accessible_board_ids
      @accessible_board_ids ||= @viewer.boards.ids.to_set
    end

    def csv_text(text)
      text.match?(/\A[[:space:]]*[=+@-]/) ? "'#{text}" : text
    end
end
