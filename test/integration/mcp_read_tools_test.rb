require "test_helper"

class McpReadToolsTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  setup do
    @previous = Rails.application.config.x.oauth.mcp_resources
    Rails.application.config.x.oauth.mcp_resources = [ Mcp::Server::RESOURCE ]
    @client = Oauth::FirstPartyClients.provision_mcp_server!(Mcp::Server::RESOURCE)
    @grant = identities(:david).access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp), audience: Mcp::Server::RESOURCE)
    @account = accounts("37s").external_account_id
    host! Mcp::Server::HOST
    https!
  end

  teardown do
    Rails.application.config.x.oauth.mcp_resources = @previous
  end

  test "one delegation lists four memberships and disambiguates matching board names and numbers" do
    other = accounts(:initech)
    [ other, accounts(:acme), Account.create!(name: "Fourth") ].each do |account|
      account.users.create!(identity: identities(:david), name: "David", role: :member, verified_at: Time.current)
    end
    board = boards(:miltons_wish_list)
    board.update!(name: boards(:writebook).name)
    board.accesses.grant_to(other.users.find_by!(identity: identities(:david)))

    assert_difference "Identity::AccessToken.delegated.count", 1 do
      assert_equal 4, tool("list_accounts").fetch("accounts").size
    end
    assert_equal true, tool("list_boards", account: @account).fetch("boards").sole["repeated_name"]
    assert_equal cards(:logo).title, tool("get_card", account: @account, number: 1)["title"]
    assert_equal cards(:radio).title, tool("get_card", url: "https://manage.meriin.com/#{other.external_account_id}/cards/1")["title"]
    [ @account, other.external_account_id ].each do |account|
      people = tool("list_people_and_tags", account: account, email_address: identities(:david).email_address).fetch("people")
      assert_equal identities(:david).email_address, people.sole["email_address"]
    end
  end

  test "a single-account grant cannot reach another membership of the same identity" do
    other = accounts(:initech)
    other.users.create!(identity: identities(:david), name: "David", role: :member, verified_at: Time.current)
    @grant.update!(account: accounts("37s"))

    assert_equal [ @account.to_s ], tool("list_accounts").fetch("accounts").pluck("account")
    assert_equal cards(:logo).title, tool("get_card", account: @account, number: 1)["title"]
    assert_match(/account not available/i, error("list_boards", account: other.external_account_id))
  end

  test "reads compact summaries and details through the API" do
    board = boards(:writebook)
    assert_equal board.name, tool("get_board", account: @account, board_id: board.id)["name"]
    assert_equal board.columns.count, tool("list_columns", account: @account, board_id: board.id)["columns"].size
    assert_equal cards(:logo).comments.count, tool("list_comments", account: @account, number: 1)["comments"].size
    assert_kind_of Array, tool("read_activity", account: @account)["activities"]
    assert tool("get_card", account: @account, number: 1).key?("description")
    assert_not tool("search_cards", account: @account)["cards"].first.key?("description")
  end

  test "private boards and unrelated accounts are inaccessible" do
    assert_match(/not found/i, error("get_board", account: @account, board_id: boards(:private).id))
    assert_match(/not found/i, error("list_columns", account: @account, board_id: boards(:private).id))
    assert_match(/not found/i, error("search_cards", account: @account, board_ids: [ boards(:private).id ]))
    assert_match(/account/i, error("list_boards", account: accounts(:acme).external_account_id))
  end

  test "search distinguishes open, done and not now and respects pagination" do
    cards(:logo).close(user: users(:david))
    cards(:layout).postpone(user: users(:david))
    open_cards = tool("search_cards", account: @account)["cards"]
    assert_empty open_cards.pluck("number") & [ 1, 2 ]
    assert_includes tool("search_cards", account: @account, stage: "done")["cards"].pluck("number"), 1
    assert_includes tool("search_cards", account: @account, stage: "not_now")["cards"].pluck("number"), 2

    18.times { |i| accounts("37s").tags.create!(title: "tag#{i}") }
    first = tool("list_people_and_tags", account: @account)
    second = tool("list_people_and_tags", account: @account, cursor: first.fetch("cursor"))
    assert_equal 15, first["tags"].size
    assert_empty first["tags"].pluck("id") & second["tags"].pluck("id")
    assert_not_empty second["tags"]
  end

  test "search reports the retry interval" do
    Rails.cache.stubs(:increment).returns(301)
    assert_match(/60 seconds/, error("search_cards", account: @account, terms: [ "logo" ]))
  end

  test "malformed route parts never reach an API action" do
    assert_no_difference "Identity::AccessToken.delegated.count" do
      error "list_boards", account: "2/account/cancellation?x="
      error "get_board", account: @account, board_id: "../"
      error "get_card", url: "https://other.example/2/cards/42"
    end
  end

  test "delegation requires a provisioned client, issuance and the delegation switch" do
    assert_no_difference "Identity::AccessToken.delegated.count" do
      with_oauth_availability(issuance: false) { assert_match(/paused/i, error("list_accounts")) }
      Oauth::TokenDelegation.stubs(:enabled?).returns(false)
      assert_match(/disabled/i, error("list_accounts"))
      Oauth::TokenDelegation.unstub(:enabled?)
      @client.destroy!
      assert_match(/provision/i, error("list_accounts"))
    end
  end

  test "internal requests restore the outer identity" do
    Current.set(identity: identities(:jz)) do
      api = Mcp::ApiDispatcher.new(@grant.raw_token)
      api.accounts
      api.request(:boards, account: @account)
      assert_equal identities(:jz), Current.identity
    end
  end

  test "only owners read time, with range totals repeated on every page and optional filters" do
    filters = { account: @account, from: "2026-03-01", to: "2026-04-30" }
    assert_match(/permission denied/i, error("read_time", **filters))
    users(:david).update!(role: :owner)
    start = Time.utc(2026, 3, 31, 21, 55)
    17.times do |i|
      cards(:logo).time_entries.create!(user: users(:jz), started_at: start + i.minutes, ended_at: start + i.minutes + 40)
    end
    cards(:text).time_entries.create!(user: users(:kevin), started_at: start, ended_at: start + 100)

    first = tool("read_time", **filters)
    second = tool("read_time", **filters, cursor: first.fetch("cursor"))
    assert_equal 15, first["entries"].size
    assert_equal 3, second["entries"].size
    assert_equal 780, first.dig("totals", "seconds")
    assert_equal first["totals"], second["totals"]
    assert_equal 680, tool("read_time", **filters, user_id: users(:jz).id).dig("totals", "seconds")
    assert_empty tool("read_time", **filters, board_id: boards(:private).id)["entries"]
  end

  test "owner card actions still pause timers and cascade deletes without writing time directly" do
    users(:david).update!(role: :owner)
    @grant = identities(:david).access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp), audience: Mcp::Server::RESOURCE, permission: :write)
    card = cards(:logo)
    entry = card.start_timer(users(:jz))
    tool "set_card_status", account: @account, number: card.number, status: "done"
    assert_equal :paused, card.timer_state(users(:jz))
    tool "delete_card", account: @account, number: card.number
    assert_not TimeEntry.exists?(entry.id)
  end

  private
    def tool(name, **arguments)
      result = call_tool(name, arguments)
      assert_not result["isError"], result.inspect
      JSON.parse(result.dig("content", 0, "text"))
    end

    def error(name, **arguments)
      result = call_tool(name, arguments)
      assert result["isError"], result.inspect
      result.dig("content", 0, "text")
    end

    def call_tool(name, arguments)
      headers = { "Authorization" => "Bearer #{@grant.raw_token}", "Accept" => "application/json, text/event-stream" }
      params = { jsonrpc: "2.0", id: 1, method: "tools/call", params: { name: name, arguments: arguments } }
      untenanted { post "/mcp", params: params, headers: headers, as: :json }
      assert_response :success
      assert_not_includes response.body, @grant.raw_token
      assert_not_includes response.body, "fizzy_dt_"
      assert_nil response.parsed_body["error"]
      response.parsed_body.fetch("result")
    end
end
