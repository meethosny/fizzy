require "test_helper"

class McpWriteToolsTest < ActionDispatch::IntegrationTest
  setup do
    @previous = Rails.application.config.x.oauth.mcp_resources
    Rails.application.config.x.oauth.mcp_resources = [ Mcp::Server::RESOURCE ]
    Oauth::FirstPartyClients.provision_mcp_server!(Mcp::Server::RESOURCE)
    @grant = identities(:david).access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp), audience: Mcp::Server::RESOURCE, permission: :write)
    @account = accounts("37s").external_account_id
    @board = boards(:writebook)
    host! Mcp::Server::HOST
    https!
  end

  teardown do
    Rails.application.config.x.oauth.mcp_resources = @previous
  end

  test "only the planned tools are exposed and each has both hints" do
    tools = rpc("tools/list").fetch("tools")
    reads = %w[ list_accounts list_boards get_board list_columns search_cards get_card list_comments list_people_and_tags read_activity read_time ]
    writes = %w[ create_card update_card move_card set_card_status add_assignees add_tags create_comment update_comment
      create_step update_step create_board update_board create_column update_column ]
    destructive = %w[ delete_card delete_comment delete_step delete_column delete_board remove_assignees remove_tags change_board_access ]
    assert_equal (reads + writes + destructive).sort, tools.pluck("name").sort
    tools.each do |tool|
      assert_equal reads.include?(tool["name"]), tool.fetch("annotations").fetch("readOnlyHint")
      assert_equal destructive.include?(tool["name"]), tool.fetch("annotations").fetch("destructiveHint")
      assert_empty tool.dig("inputSchema", "properties").keys & %w[ created_at last_active_at ]
    end
  end

  test "a retry finishes the same card and only adds missing assignments and tags" do
    params = { board_id: @board.id, title: "Request", assignee_ids: [ users(:jz).id ], tags: [ "new-tag" ] }
    assert_difference "Card.count", 1 do
      assert_match(/tag/i, error("create_card", **params))
      assert_not Tag.exists?(title: "new-tag")
      first = tool("create_card", **params, create_missing: true)
      assert_equal first["id"], tool("create_card", **params, create_missing: true)["id"]
    end
    card = @board.cards.find_by!(title: "Request")
    assert_equal users(:david), card.creator
    assert_equal [ users(:jz) ], card.assignees.to_a
    assert_equal [ "new-tag" ], card.tags.pluck(:title)
    tool "update_card", number: card.number, description: "Please review"
    assert_equal "Please review", card.reload.description.to_plain_text
  end

  test "a retry finds a postponed card without creating a duplicate" do
    params = { board_id: @board.id, title: "Postponed request" }
    first = tool("create_card", **params)
    tool "move_card", number: first["number"], stage: "not_now"
    assert_no_difference "Card.count" do
      assert_equal first["id"], tool("create_card", **params)["id"]
    end
  end

  test "the postponed card scan stops at the page limit before writing" do
    Current.set(user: users(:david)) do
      16.times { |i| @board.cards.create!(title: "Later #{i}", status: :published).postpone }
    end

    stub_const(Mcp::ApiDispatcher, :MAX_PAGES, 1) do
      assert_no_difference "Card.count" do
        assert_match(/page limit/i, error("create_card", board_id: @board.id, title: "Request"))
      end
    end
  end

  test "adding and removing an assignment or a tag twice has the same effect as once" do
    card = cards(:logo)
    2.times do
      tool "add_assignees", number: 1, assignee_ids: [ users(:jz).id ]
      tool "add_tags", number: 1, tags: [ "#Web" ]
    end
    assert_includes card.reload.assignees, users(:jz)
    assert_includes card.tags, tags(:web)
    2.times do
      tool "remove_assignees", number: 1, assignee_ids: [ users(:jz).id ]
      tool "remove_tags", number: 1, tags: [ "web" ]
    end
    assert_not_includes card.reload.assignees, users(:jz)
    assert_not_includes card.tags, tags(:web)
  end

  test "moves through each stage and updates status" do
    card = cards(:logo)
    column = columns(:writebook_review)
    tool "move_card", number: 1, stage: "column", column_id: column.id
    assert_equal column, card.reload.column
    tool "move_card", number: 1, stage: "not_now"
    assert card.reload.postponed?
    tool "move_card", number: 1, stage: "done"
    assert card.reload.closed?
    tool "move_card", number: 1, stage: "triage"
    assert card.reload.awaiting_triage?
    tool "set_card_status", number: 1, status: "golden"
    assert card.reload.golden?
    tool "set_card_status", number: 1, status: "not_now"
    tool "set_card_status", number: 1, status: "open"
    assert card.reload.active?
  end

  test "new boards stay open to everyone until a member is removed" do
    id = tool("create_board", name: "Review").fetch("id")
    board = Board.find(id)
    assert board.all_access?

    tool "change_board_access", board_id: id, add: [ users(:jz).id ]
    assert board.reload.all_access?

    tool "change_board_access", board_id: id, remove: [ users(:jz).id ]
    assert_not board.reload.all_access?
    assert_equal (board.account.users.active.ids - [ users(:jz).id ]).sort, board.users.ids.sort
  end

  test "a concurrent access grant is preserved and the requested change is refused" do
    @board.update!(all_access: false)
    grant_access = ->(event) do
      @board.accesses.grant_to(users(:jason)) if event.payload[:controller] == "UsersController"
    end

    ActiveSupport::Notifications.subscribed(grant_access, "process_action.action_controller") do
      assert_match(/access changed/i, error("change_board_access", board_id: @board.id, remove: [ users(:jz).id ]))
    end
    assert_includes @board.reload.users, users(:jason)
    assert_includes @board.users, users(:jz)
  end

  test "a new member joining an all-access board prevents a stale replacement" do
    join = ->(event) do
      if event.payload[:controller] == "UsersController" && !@joined
        @joined = @board.account.users.create!(name: "New member", role: :member, identity: identities(:mike))
      end
    end

    ActiveSupport::Notifications.subscribed(join, "process_action.action_controller") do
      assert_match(/access changed/i, error("change_board_access", board_id: @board.id, remove: [ users(:jz).id ]))
    end
    assert @board.reload.all_access?
    assert_includes @board.users, @joined
  end

  test "only the access tool changes membership and keeps existing people" do
    id = tool("create_board", name: "Review").fetch("id")
    tool "change_board_access", board_id: id, remove: [ users(:kevin).id, users(:jason).id ]
    tool "change_board_access", board_id: id, add: [ users(:kevin).id ]
    error "update_board", board_id: id, name: "Unsafe", user_ids: []
    tool "update_board", board_id: id, name: "Renamed"
    assert_equal [ users(:david), users(:jz), users(:kevin) ].map(&:id).sort, Board.find(id).users.ids.sort
    tool "change_board_access", board_id: id, remove: [ users(:jz).id ]
    assert_not_includes Board.find(id).users, users(:jz)

    column = tool("create_column", board_id: id, name: "Ready")
    tool "update_column", board_id: id, column_id: column["id"], name: "Waiting"
    assert_equal "Waiting", Column.find(column["id"]).name
    tool "delete_column", board_id: id, column_id: column["id"]
    tool "delete_board", board_id: id
    assert_not Board.exists?(id)
  end

  test "edits and deletes steps and own comments but not another person's comment" do
    step = tool("create_step", number: 1, content: "Verify")
    tool "update_step", number: 1, step_id: step["id"], completed: true
    assert cards(:logo).steps.find(step["id"]).completed?
    tool "delete_step", number: 1, step_id: step["id"]
    comment = tool("create_comment", number: 1, body: "Hello")
    tool "update_comment", number: 1, comment_id: comment["id"], body: "Updated"
    assert_equal "Updated", Comment.find(comment["id"]).body.to_plain_text
    tool "delete_comment", number: 1, comment_id: comment["id"]
    assert_not Comment.exists?(comment["id"])
    assert_match(/permission/i, error("delete_comment", number: 1, comment_id: comments(:logo_agreement_jz).id))
  end

  test "card deletion respects board access and read-only grants cannot write" do
    card = Current.set(user: users(:kevin)) { boards(:private).cards.create!(title: "Secret", status: :published) }
    assert_match(/not found/i, error("delete_card", number: card.number))
    assert Card.exists?(card.id)
    id = cards(:logo).id
    tool "delete_card", number: 1
    assert_not Card.exists?(id)
    @grant.update!(permission: :read)
    assert_match(/permission/i, error("delete_card", number: 2))
  end

  test "tools reject attempts to backdate new or existing work" do
    calls = {
      "create_card" => { board_id: @board.id, title: "Backdated" },
      "update_card" => { number: 1, title: "Backdated" },
      "create_comment" => { number: 1, body: "Backdated" },
      "update_comment" => { number: 2, comment_id: comments(:layout_overflowing_david).id, body: "Backdated" }
    }
    assert_no_difference [ "Card.count", "Comment.count", "Identity::AccessToken.delegated.count" ] do
      calls.each do |name, arguments|
        error name, **arguments, created_at: 1.year.ago.iso8601
        error name, **arguments, last_active_at: 1.year.ago.iso8601
      end
    end
  end

  test "timestamps and access fields cannot pass through the dispatcher" do
    api = Mcp::ApiDispatcher.new(@grant.raw_token)
    forged = { created_at: 1.year.ago.iso8601, last_active_at: 1.year.ago.iso8601 }
    card = api.request(:create_card, account: @account, board_id: @board.id, title: "Fresh", **forged).data
    ref = { account: @account, number: card[:number] }
    api.request(:update_card, **ref, title: "New", **forged)
    comment = api.request(:create_comment, **ref, body: "New", **forged).data
    api.request(:update_comment, **ref, comment_id: comment[:id], body: "Edited", **forged)
    assert_recent Card.find(card[:id]).created_at
    assert_recent Card.find(card[:id]).last_active_at
    assert_recent Comment.find(comment[:id]).created_at
    api.request(:update_board, account: @account, board_id: @board.id, name: "Changed", all_access: false, user_ids: [])
    assert @board.reload.all_access?
    assert_includes @board.users, users(:jz)
    assert_raises(KeyError) { api.request(:publication, account: @account) }
    assert_raises(KeyError) { api.request(:cancellation, account: @account) }
  end

  private
    def assert_recent(time)
      assert_in_delta Time.current.to_i, time.to_i, 30
    end

    def tool(name, **arguments)
      result = rpc("tools/call", name: name, arguments: arguments.merge(account: @account))
      assert_not result["isError"], result.inspect
      JSON.parse(result.dig("content", 0, "text"))
    end

    def error(name, **arguments)
      result = rpc("tools/call", name: name, arguments: arguments.merge(account: @account))
      assert result["isError"], result.inspect
      result.dig("content", 0, "text")
    end

    def rpc(method, **params)
      headers = { "Authorization" => "Bearer #{@grant.raw_token}", "Accept" => "application/json, text/event-stream" }
      untenanted { post "/mcp", params: { jsonrpc: "2.0", id: 1, method: method, params: params }, headers: headers, as: :json }
      assert_response :success
      assert_nil response.parsed_body["error"]
      response.parsed_body.fetch("result")
    end
end
