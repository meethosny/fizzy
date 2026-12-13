require "test_helper"

class Account::TimeReportTest < ActiveSupport::TestCase
  setup do
    @card = cards(:logo)
    @user = users(:jz)
    @zone = Account::TimeReport::CAIRO
  end

  test "Cairo start month gets the whole interval regardless of viewer time zone" do
    Time.use_zone("America/Los_Angeles") do
      entry = @card.time_entries.create!(user: @user, started_at: @zone.local(2026, 3, 31, 23), ended_at: @zone.local(2026, 4, 1, 1))
      april = @card.time_entries.create!(user: users(:kevin), started_at: @zone.local(2026, 4, 1, 0, 30), ended_at: @zone.local(2026, 4, 1, 1))
      assert_equal 3, april.started_at.utc.month
      assert_equal [ entry ], report(3).completed
      assert_equal 7200, report(3).total_seconds
      assert_equal [ april ], report(4).completed
    end
  end

  test "seconds reconcile for all groupings and include flagged work by inactive people" do
    start = @zone.local(2026, 3, 2)
    @card.time_entries.create!(user: @user, started_at: start, ended_at: start + 61, auto_paused: true)
    cards(:layout).time_entries.create!(user: @user, started_at: start + 61, ended_at: start + 120)
    @user.deactivate
    @card.time_entries.create!(user: users(:kevin), started_at: start)
    cards(:radio).time_entries.create!(user: users(:mike), started_at: start, ended_at: start + 200)

    march = report(3)
    assert_equal 120, march.total_seconds
    assert_equal({ @user => 120 }, march.by_person)
    assert_equal({ @card => 61, cards(:layout) => 59 }, march.by_card)
    assert_equal({ @card.board => 120 }, march.by_board)
    assert_equal 1, march.completed.count(&:auto_paused?)
    assert_equal 1, march.entries.count(&:running?)
    assert_no_queries { march.to_csv }
  end

  private
    def report(month)
      from = Date.new(2026, month, 1)
      Account::TimeReport.new(Current.account, viewer: users(:jason), from: from, to: from.end_of_month)
    end
end
