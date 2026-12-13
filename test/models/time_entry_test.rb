require "test_helper"

class TimeEntryTest < ActiveSupport::TestCase
  test "a late pause records exactly eight hours and flags the entry" do
    user = users(:david)
    card = cards(:logo)
    entry = card.start_timer(user)
    travel 8.hours + 3.minutes
    assert_equal 28800, entry.seconds
    card.pause_timer(user)
    assert_equal entry.started_at + 8.hours, entry.reload.ended_at
    assert entry.auto_paused?
    assert_not entry.stopped?
  end

  test "sweep caps only overdue timers and cannot overwrite a manual pause" do
    freeze_time
    card = cards(:logo)
    old = card.time_entries.create!(user: users(:jz), started_at: 490.minutes.ago)
    recent = card.time_entries.create!(user: users(:kevin), started_at: 470.minutes.ago)
    stale = card.start_timer(users(:david))
    card.stop_timer(users(:david))

    assert_turbo_stream_broadcasts([ identities(:jz), :timer ], count: 1) do
      TimeEntry.pause_all_overdue
    end
    assert_equal old.started_at + 8.hours, old.reload.ended_at
    assert old.auto_paused?
    assert recent.reload.running?
    assert_not stale.end_timer(at: 9.hours.from_now)
    assert stale.reload.stopped?
    assert_not stale.auto_paused?
  end

  test "moving a card and revoking board access retain its time" do
    Current.session = sessions(:kevin)
    card = cards(:logo)
    entry = card.start_timer(users(:david))
    card.move_to(boards(:private))
    card.clean_inaccessible_data
    assert entry.reload.running?

    board = boards(:writebook)
    board.update!(all_access: false)
    board.accesses.revoke_from(users(:kevin))
    board.clean_inaccessible_data_for(users(:kevin))
    assert time_entries(:shipping).reload.stopped?
  end
end
