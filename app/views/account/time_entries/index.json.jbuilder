json.totals do
  json.seconds @report.total_seconds
  json.by_person @report.by_person.to_a do |person, seconds|
    json.extract! person, :id, :name
    json.seconds seconds
  end
  json.by_board @report.by_board.to_a do |board, seconds|
    json.extract! board, :id, :name
    json.seconds seconds
  end
  json.by_card @report.by_card.to_a do |card, seconds|
    json.extract! card, :id, :number, :title, :board_id
    json.seconds seconds
  end
end

json.entries @page.records do |entry|
  json.person entry.user, :id, :name
  json.board entry.card.board, :id, :name
  json.card entry.card, :id, :number, :title
  json.started_at entry.started_at.in_time_zone(Account::TimeReport::CAIRO).iso8601
  json.ended_at entry.ended_at&.in_time_zone(Account::TimeReport::CAIRO)&.iso8601
  json.seconds entry.seconds
  json.running entry.running?
  json.flagged entry.auto_paused?
end
