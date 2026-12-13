require "test_helper"

class Card::TimeableTest < ActiveSupport::TestCase
  setup do
    freeze_time
    Current.session = sessions(:david)
    @user = users(:david)
    @card = cards(:logo)
  end

  test "start, pause, stop and start again retain the stretches" do
    assert_equal :idle, @card.timer_state(@user)
    @card.start_timer(@user)
    assert_equal :running, @card.timer_state(@user)
    travel 10.minutes
    assert_no_difference "TimeEntry.count" do
      @card.start_timer(@user)
      @card.pause_timer(@user)
      @card.pause_timer(@user)
      assert_equal :paused, @card.timer_state(@user)
      @card.stop_timer(@user)
      assert_equal :finished, @card.timer_state(@user)
    end

    travel 1.day
    @card.start_timer(@user)
    assert_equal :running, @card.timer_state(@user)
    travel 5.minutes
    @card.stop_timer(@user)
    assert_equal :finished, @card.timer_state(@user)
    assert_equal 900, @card.recorded_seconds
    assert_equal 2, @card.time_entries.count
  end

  test "only active cards can be timed" do
    @card.postpone
    assert_no_difference "TimeEntry.count" do
      @card.start_timer(@user)
      cards(:shipping).start_timer(@user)
      cards(:unfinished_thoughts).start_timer(users(:mike))
    end
  end

  test "a start in another account switches at the same instant" do
    other = accounts(:initech).users.create!(identity: @user.identity, role: :member, name: @user.name)
    first = @card.start_timer(@user)
    travel 2.hours
    second = cards(:radio).start_timer(other)
    assert_equal second.started_at, first.reload.ended_at
    assert_equal :paused, @card.timer_state(@user)
    assert_equal second, @user.running_timer
  end

  test "personal totals and running state are independent of other entries" do
    @card.start_timer(@user)
    travel 5.minutes
    @card.start_timer(users(:kevin))
    travel 1.minute
    @card.time_entries.create!(user: @user, started_at: 2.hours.ago, ended_at: 1.hour.ago, stopped: true)
    assert_equal :running, @card.timer_state(@user)
    assert_equal 3960, @card.recorded_seconds(@user)
    assert_equal 60, @card.recorded_seconds(users(:kevin))
    assert_equal 4020, @card.recorded_seconds
  end
end
