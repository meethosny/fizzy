require "test_helper"

class Cards::TimeEntriesControllerTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  setup do
    sign_in_as :kevin
    @card = cards(:logo)
    @user = users(:david)
    @params = { user_id: @user.id, started_at: "2026-01-02T10:00", ended_at: "2026-01-02T10:45" }
  end

  test "add, correct and delete in the viewer's time zone" do
    cookies[:timezone] = "Asia/Tokyo"
    get new_card_time_entry_path(@card)
    assert_select "option[value=?]", @user.id
    assert_includes response.body, "Asia/Tokyo"
    post card_time_entries_path(@card), params: { time_entry: @params }
    assert_redirected_to card_time_entries_path(@card)
    entry = @card.time_entries.sole
    assert_equal 2700, @card.recorded_seconds(@user)
    assert_equal 1, entry.started_at.utc.hour
    entry.update!(auto_paused: true)
    get edit_card_time_entry_path(@card, entry)
    assert_response :success
    patch card_time_entry_path(@card, entry), params: { time_entry: { ended_at: "2026-01-02T11:00" } }
    follow_redirect!
    assert_response :success
    assert_includes response.body, "2026-01-02 11:00:00"
    assert_equal 3600, entry.reload.seconds
    assert_equal users(:kevin), entry.editor
    assert entry.edited_at
    assert_not entry.auto_paused?
    delete card_time_entry_path(@card, entry)
    assert_equal 0, @card.recorded_seconds(@user)
  end

  test "a finished person stays finished after a later entry" do
    @card.time_entries.create!(user: @user, started_at: "2025-01-01", ended_at: "2025-01-02", stopped: true)
    post card_time_entries_path(@card), params: { time_entry: @params }
    assert_equal :finished, @card.timer_state(@user)
  end

  test "reject reversed times and overlaps on other cards including running timers" do
    post card_time_entries_path(@card), params: { time_entry: @params.merge(ended_at: "2026-01-02T09:59") }
    assert_response :unprocessable_entity
    assert_select "[role=alert]"
    other = cards(:layout).time_entries.create!(user: @user, started_at: "2026-01-02T10:15")
    [ nil, "2026-01-02T10:20" ].each do |ending|
      other.update!(ended_at: ending)
      post card_time_entries_path(@card), params: { time_entry: @params }
      assert_response :unprocessable_entity
      assert_includes response.body, "overlaps"
    end
    assert_empty @card.time_entries
  end

  test "members cannot manage entries" do
    logout_and_sign_in_as :david
    entry = time_entries(:shipping)
    card = entry.card
    get card_time_entries_path(card)
    assert_response :forbidden
    get new_card_time_entry_path(card)
    assert_response :forbidden
    post card_time_entries_path(card), params: { time_entry: @params }
    assert_response :forbidden
    get edit_card_time_entry_path(card, entry)
    assert_response :forbidden
    patch card_time_entry_path(card, entry), params: { time_entry: @params }
    assert_response :forbidden
    delete card_time_entry_path(card, entry)
    assert_response :forbidden
  end

  test "admin tokens are refused before changing time" do
    sign_out
    with_oauth_availability do
      [ nil, oauth_clients(:mcp_client) ].each do |client|
        token = identities(:kevin).access_tokens.create!(permission: :write, oauth_client: client)
        post card_time_entries_path(@card), as: :json, params: { time_entry: @params }, headers: { "Authorization" => "Bearer #{token.raw_token}" }
        assert_response :forbidden
      end
    end
    assert_empty @card.time_entries
  end

  test "corrections check the same identity in other accounts and allow adjacent intervals" do
    other = accounts(:initech).users.create!(identity: @user.identity, name: "David", role: :member)
    cards(:radio).time_entries.create!(user: other, started_at: "2026-01-02T10:30", ended_at: "2026-01-02T11:00")
    post card_time_entries_path(@card), params: { time_entry: @params }
    assert_response :unprocessable_entity
    post card_time_entries_path(@card), params: { time_entry: @params.merge(ended_at: "2026-01-02T10:30") }
    assert_redirected_to card_time_entries_path(@card)
    follow_redirect!
    logout_and_sign_in_as :david
    get card_timer_path(@card)
    assert_response :success
    assert_includes response.body, "0h 30m"
  end
end
