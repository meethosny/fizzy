require "test_helper"

class My::TimersControllerTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  setup do
    sign_in_as :david
    @user = users(:david)
  end

  test "the identity stream and cross-account controls follow the running entry" do
    other = accounts(:initech).users.create!(identity: @user.identity, name: "David", role: :member)
    card = cards(:radio)
    broadcasts = capture_turbo_stream_broadcasts([ @user.identity, :timer ]) do
      card.start_timer(other)
    end
    slug = other.account.slug
    assert_includes broadcasts.sole.to_html, card_path(card, script_name: slug)
    assert_includes broadcasts.sole.to_html, my_timer_pause_path(script_name: slug)
    assert_includes broadcasts.sole.to_html, my_timer_stop_path(script_name: slug)
    get my_timer_path
    assert_select "a[href=?]", card_path(card, script_name: slug), text: "#1"
    assert_select "time[datetime]"
    assert_select "form[action=?]", my_timer_pause_path(script_name: slug)
    assert_select "form[action=?]", my_timer_stop_path(script_name: slug)
    post my_timer_pause_path(script_name: slug), params: { entry_id: other.running_timer.id }, as: :turbo_stream
    assert_response :success
    assert_equal :paused, card.timer_state(other)
    get my_timer_path
    assert_select "time", count: 0
  end

  test "notifications show the frame and the bar works after a private move" do
    get notifications_path
    assert_select "turbo-frame#my_timer"
    entry = cards(:logo).start_timer(@user)
    with_current_user(:kevin) { cards(:logo).move_to(boards(:private)) }
    get my_timer_path
    assert_select "a", count: 0
    post my_timer_pause_path, params: { entry_id: entry.id }, as: :turbo_stream
    assert_not entry.reload.running?
    assert_not entry.stopped?
  end

  test "a stale bar cannot stop the new timer, another person's timer or mark the old one finished" do
    old = cards(:logo).start_timer(@user)
    current = cards(:layout).start_timer(@user)
    other = cards(:text).start_timer(users(:kevin))
    [ old, other ].each do |entry|
      post my_timer_stop_path, params: { entry_id: entry.id }, as: :turbo_stream
      assert_includes response.body, current.id
      assert_not entry.reload.stopped?
    end
    assert current.reload.running?
    assert other.reload.running?
    post my_timer_stop_path, params: { entry_id: current.id }, as: :turbo_stream
    assert current.reload.stopped?
  end

  test "tokens cannot read or pause timers" do
    sign_out
    entry = cards(:logo).start_timer(@user)
    with_oauth_availability do
      [ nil, oauth_clients(:mcp_client) ].each do |client|
        token = @user.identity.access_tokens.create!(permission: :write, oauth_client: client)
        headers = { "Authorization" => "Bearer #{token.raw_token}" }
        get my_timer_path, as: :json, headers: headers
        assert_response :forbidden
        post my_timer_pause_path, as: :json, params: { entry_id: entry.id }, headers: headers
        assert_response :forbidden
        assert entry.reload.running?
      end
    end
  end
end
