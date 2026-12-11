require "application_system_test_case"

class MainMenuTest < ApplicationSystemTestCase
  test "the whole menu is loaded before it opens" do
    sign_in_as(users(:kevin))
    visit board_url(boards(:writebook))

    assert_selector "turbo-frame#my_menu[complete]", visible: :all

    send_keys "j"
    within "dialog.nav__menu[open]" do
      assert_selector "a", text: boards(:writebook).name
      assert_selector "a", text: users(:david).name
    end

    first_item = find("dialog.nav__menu [aria-selected=true]")
    send_keys :down
    assert_no_selector "dialog.nav__menu [aria-selected=true]##{first_item[:id]}"
    assert_selector "dialog.nav__menu [aria-selected=true]"
  end
end
