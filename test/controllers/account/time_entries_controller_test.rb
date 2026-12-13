require "test_helper"

class Account::TimeEntriesControllerTest < ActionDispatch::IntegrationTest
  setup do
    @previous = Rails.application.config.x.oauth.mcp_resources
    Rails.application.config.x.oauth.mcp_resources = [ Mcp::Server::RESOURCE ]
    @client = Oauth::FirstPartyClients.provision_mcp_server!(Mcp::Server::RESOURCE)
    @path = account_time_entries_path(from: "2026-03-31", to: "2026-04-01")
  end

  teardown do
    Rails.application.config.x.oauth.mcp_resources = @previous
  end

  test "an owner can read inaccessible titles, flagged and running entries across Cairo months" do
    zone = Account::TimeReport::CAIRO
    start = zone.local(2026, 3, 31, 0, 15)
    card = cards(:logo)
    assert_not card.board.accessible_to?(users(:jason))
    card.time_entries.create!(user: users(:jz), started_at: start, ended_at: start + 61, auto_paused: true)
    cards(:layout).time_entries.create!(user: users(:kevin), started_at: zone.local(2026, 4, 1, 23))
    cards(:text).time_entries.create!(user: users(:david), started_at: zone.local(2026, 4, 2))
    cards(:radio).time_entries.create!(user: users(:mike), started_at: start)
    token = delegate(:jason)
    get @path, as: :json, headers: bearer(token)
    assert_response :success
    body = response.parsed_body
    assert_equal 61, body.dig("totals", "seconds")
    %w[ by_person by_board by_card ].each do |group|
      assert_equal 61, body.dig("totals", group).sole["seconds"]
    end
    rows = body.fetch("entries")
    assert_equal 2, rows.size
    assert_equal card.title, rows.first.dig("card", "title")
    assert_equal start.iso8601, rows.first["started_at"]
    assert rows.first["flagged"]
    assert rows.last["running"]
    assert_nil rows.last["ended_at"]

    get account_time_entries_path(from: "2026-02-30", to: "2026-04-01"), as: :json, headers: bearer(token)
    assert_response :bad_request
  end

  test "nonowners, personal tokens, other apps, undelegated MCP client and cookie sessions cannot query" do
    Account::TimeReport.expects(:new).never
    tokens = [ nil, oauth_clients(:mcp_client), @client ].map do |client|
      identities(:jason).access_tokens.create!(oauth_client: client)
    end
    tokens.push(delegate(:kevin), delegate(:david))

    tokens.each do |token|
      get @path, as: :json, headers: bearer(token)
      assert_response :forbidden
    end
    sign_in_as :jason
    get @path, as: :json
    assert_response :forbidden
  end

  test "write-capable delegation cannot start a timer" do
    boards(:writebook).accesses.grant_to(users(:jason))
    assert_no_difference "TimeEntry.count" do
      post card_timer_path(cards(:logo)), as: :json, headers: bearer(delegate(:jason))
      assert_response :forbidden
    end
  end

  private
    def delegate(identity)
      grant = identities(identity).access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp),
        audience: Mcp::Server::RESOURCE, permission: :write, account: accounts("37s"))
      Oauth::TokenDelegation.new(client: @client, subject_token: grant.raw_token, api_resource: Mcp::Server::ISSUER.method(:==)).validate!.mint!
    end

    def bearer(token)
      { "Authorization" => "Bearer #{token.raw_token}" }
    end
end
