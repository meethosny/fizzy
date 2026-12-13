require "test_helper"
require "csv"

class Account::TimeReportsControllerTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  setup do
    sign_in_as :kevin
    @card = cards(:logo)
    with_current_user(:kevin) { @card.update!(title: "=تصميم, الهوية") }
    start = Account::TimeReport::CAIRO.local(2026, 3, 3, 12)
    @card.time_entries.create!(user: users(:jz), started_at: start, ended_at: start + 3661, auto_paused: true)
    @card.time_entries.create!(user: users(:david), started_at: start)
  end

  test "monthly summary, review link and empty state" do
    get account_time_report_path(month: "2026-03")
    assert_response :success
    assert_includes response.body, "1:01:01 total"
    assert_includes response.body, "1 flagged"
    assert_includes response.body, "1 still running"
    assert_select "a[href=?]", card_time_entries_path(@card)
    assert_select "tbody tr", count: 1
    assert_select "td strong", text: "Flagged"
    get account_time_report_path(month: "2026-02")
    assert_includes response.body, "No completed entries"
    get account_time_report_path(month: "2026-14")
    assert_response :bad_request
  end

  test "CSV preserves Arabic, protects formula cells and excludes running entries" do
    get account_time_report_path(month: "2026-03", format: :csv)
    assert_response :success
    body = response.body.force_encoding("UTF-8")
    assert body.start_with?("\uFEFF")
    row = CSV.parse(body.delete_prefix("\uFEFF"), headers: true).sole
    assert_equal "'#{@card.title}", row["Card title"]
    assert_equal "2026-03-03 12:00:00", row["Start (Cairo)"]
    assert_equal "3661", row["Seconds"]
    assert_equal "1:01:01", row["h:mm:ss"]
    assert_equal "Yes", row["Flagged"]
  end

  test "private titles in the report and CSV are visible only to owners without access" do
    accesses(:writebook_kevin).destroy!
    [ :html, :csv ].each do |format|
      get account_time_report_path(month: "2026-03", format: format)
      assert_not_includes response.body.force_encoding("UTF-8"), @card.title
      assert_includes response.body, "Private card #1"
      assert_includes response.body, "1:01:01"
    end
    logout_and_sign_in_as :jason
    get account_time_report_path(month: "2026-03")
    assert_includes response.body, @card.title
    assert_not @card.board.accessible_to?(users(:jason))
  end

  test "members and tokens are refused" do
    logout_and_sign_in_as :david
    [ :html, :csv ].each do |format|
      get account_time_report_path(format: format)
      assert_response :forbidden
    end
    sign_out
    with_oauth_availability do
      [ nil, oauth_clients(:mcp_client) ].each do |client|
        token = identities(:jason).access_tokens.create!(permission: :write, oauth_client: client)
        get account_time_report_path, as: :json, headers: { "Authorization" => "Bearer #{token.raw_token}" }
        assert_response :forbidden
      end
    end
  end
end
