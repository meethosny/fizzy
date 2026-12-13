require "test_helper"

class TimeEntriesHelperTest < ActionView::TestCase
  test "format the summed seconds as hours and whole minutes" do
    assert_equal "0h 00m", time_duration(0)
    assert_equal "0h 00m", time_duration(59)
    assert_equal "1h 00m", time_duration(3600)
    assert_equal "8h 20m", time_duration(30000)
  end
end
