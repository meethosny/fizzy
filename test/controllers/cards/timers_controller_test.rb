require "test_helper"

class Cards::TimersControllerTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  setup do
    sign_in_as :david
    @card = cards(:logo)
  end

  test "start and pause replace controls and touch activity quietly" do
    assert_no_difference [ "Event.count", "Notification.count" ] do
      assert_changes -> { @card.reload.last_active_at } do
        post card_timer_path(@card), as: :turbo_stream
        assert_turbo_stream action: :replace, target: dom_id(@card, :timer)
        assert_includes response.body, "Pause"
        assert_includes response.body, "Stop"
      end
      travel 1.minute
      assert_changes -> { @card.reload.last_active_at } do
        post card_timer_pause_path(@card), as: :turbo_stream
      end
      post card_timer_stop_path(@card), as: :turbo_stream
      assert_includes response.body, "Start again"
    end
  end

  test "members see totals, admins also see names and states, and another pause invalidates the etag" do
    @card.start_timer(users(:kevin))
    get card_timer_path(@card)
    assert_select "turbo-frame.card-timer:not([src])"
    etag = response.headers["ETag"]
    travel 5.minutes
    @card.pause_timer(users(:kevin))
    get card_timer_path(@card), headers: { "If-None-Match" => etag }
    assert_response :success
    assert_includes response.body, "0h 05m"
    assert_includes response.body, "0h 00m"
    assert_not_includes response.body, "Kevin"

    logout_and_sign_in_as :kevin
    get card_timer_path(@card)
    assert_includes response.body, "Kevin"
    assert_includes response.body, "Paused"
  end

  test "stale starts and lost board access" do
    assert_no_difference "TimeEntry.count" do
      post card_timer_path(cards(:shipping)), as: :turbo_stream
      assert_response :success
      assert_not_includes response.body, "Start"
      accesses(:writebook_david).destroy!
      post card_timer_path(@card), as: :turbo_stream
      assert_response :not_found
    end
  end

  test "no API tokens or JSON writes" do
    assert_no_difference "TimeEntry.count" do
      post card_timer_path(@card), as: :json
      assert_response :not_acceptable
      sign_out
      accesses(:writebook_david).destroy!
      with_oauth_availability do
        [ nil, oauth_clients(:mcp_client) ].each do |client|
          token = identities(:david).access_tokens.create!(permission: :write, oauth_client: client)
          post card_timer_path(@card), as: :json, headers: { "Authorization" => "Bearer #{token.raw_token}" }
          assert_response :forbidden
        end
      end
    end
  end
end
