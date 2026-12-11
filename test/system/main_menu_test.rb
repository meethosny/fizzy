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

  test "hovering the menu while its response renders does not request it again" do
    sign_in_as(users(:kevin))
    visit board_url(boards(:writebook))
    assert_selector "turbo-frame#my_menu[complete]", visible: :all

    # Turbo clears busy before it renders the response, so hover lands between the two
    page.execute_script <<~JS
      window.menuRequests = 0
      document.addEventListener("turbo:before-fetch-request", event => {
        if (event.detail.url.pathname.endsWith("/my/menu")) window.menuRequests++
      })
      const frame = document.getElementById("my_menu")
      frame.addEventListener("turbo:before-fetch-response", () => {
        setTimeout(() => document.querySelector("nav.nav").dispatchEvent(new Event("mouseenter")))
      }, { once: true })
      frame.reload()
    JS

    assert_selector "turbo-frame#my_menu[complete]", visible: :all
    assert_equal 1, page.evaluate_script("window.menuRequests")
  end

  test "opening the menu retries a load that did not complete" do
    sign_in_as(users(:kevin))
    visit board_url(boards(:writebook))
    assert_selector "turbo-frame#my_menu[complete]", visible: :all

    # A request that fails at the network level leaves the frame without `complete` and its contents unloaded
    page.execute_script <<~JS
      const frame = document.getElementById("my_menu")
      frame.removeAttribute("complete")
      frame.innerHTML = "<p id='unloaded_menu'>Unloaded</p>"
    JS

    send_keys "j"
    within "dialog.nav__menu[open]" do
      assert_selector "a", text: boards(:writebook).name
      assert_no_selector "#unloaded_menu"
    end
  end
end
