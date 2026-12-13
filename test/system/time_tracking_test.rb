require "application_system_test_case"

class TimeTrackingTest < ApplicationSystemTestCase
  test "start on a card and pause from notifications" do
    sign_in_as users(:david)
    visit card_path(cards(:logo))
    within ".card-timer" do
      click_button "Start"
      assert_button "Pause"
    end
    assert_selector "#my_timer time"
    visit notifications_path
    within "#my_timer" do
      assert_link "#1"
      click_button "Pause"
      assert_no_selector "time"
    end
    assert_equal :paused, cards(:logo).timer_state(users(:david))
  end
end
