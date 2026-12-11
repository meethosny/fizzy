class Mcp::Tools::Boards < Mcp::Server::Toolset
  tool "list_boards", "List accessible boards. A repeated name also appears in another account.",
      access: :read, required: %i[ account ], account: ACCOUNT, cursor: NUMBER do |api, account:, cursor: nil|
    boards = api.request(:boards, account: account, page: cursor)
    other_names = api.accounts.excluding(api.membership(account)).flat_map do |entry|
      api.records(:boards, account: entry[:slug].delete_prefix("/")).pluck(:name)
    end
    boards.page(:boards) do |board|
      board.slice(:id, :name, :url).merge(repeated_name: other_names.include?(board[:name]))
    end
  end

  tool "get_board", "Read one board and its access settings.", access: :read,
      required: %i[ account board_id ], account: ACCOUNT, board_id: ID do |api, **params|
    api.request(:board, **params).data.slice(:id, :name, :url, :all_access, :user_ids, :auto_postpone_period_in_days)
  end

  tool "create_board", "Create a board accessible to everyone in the account.", access: :write,
      required: %i[ account name ], account: ACCOUNT, name: TEXT, auto_postpone_period_in_days: NUMBER do |api, **params|
    api.request(:create_board, **params).data.slice(:id, :name, :url)
  end

  tool "update_board", "Rename a board or change its auto-postpone period.", access: :write,
      required: %i[ account board_id ], account: ACCOUNT, board_id: ID, name: TEXT, auto_postpone_period_in_days: NUMBER do |api, **params|
    api.request(:update_board, **params).data.slice(:id, :name, :url, :auto_postpone_period_in_days)
  end

  tool "change_board_access", "Add or remove account user IDs. Removing from an everyone board makes it private to remaining members.",
      access: :destructive, required: %i[ account board_id ], account: ACCOUNT, board_id: ID, add: IDS, remove: IDS do |api, account:, board_id:, add: [], remove: []|
    raise Mcp::ApiDispatcher::Error, "Choose either add or remove for each person." if add.intersect?(remove)

    board = api.request(:board, account: account, board_id: board_id).data
    people = api.records(:users, account: account).pluck(:id)
    raise Mcp::ApiDispatcher::Error, "Unknown account member." unless ((add | remove) - people).empty?

    current = board[:all_access] ? people : board.fetch(:user_ids)
    revised = (current | add) - remove
    if revised != current
      ApplicationRecord.uncached do
        latest = api.request(:board, account: account, board_id: board_id).data
        latest_ids = latest[:all_access] ? api.records(:users, account: account).pluck(:id) : latest.fetch(:user_ids)
        if latest[:all_access] != board[:all_access] || latest_ids.sort != current.sort
          raise Mcp::ApiDispatcher::Error, "Board access changed. Review the current members and try again."
        end
      end

      board = api.request(:change_board_access, account: account, board_id: board_id, user_ids: revised).data
    end
    board.slice(:id, :name, :all_access, :user_ids, :success)
  end

  tool "delete_board", "Delete a board and its cards.", access: :destructive,
      required: %i[ account board_id ], account: ACCOUNT, board_id: ID do |api, **params|
    api.request(:delete_board, **params).data
  end
end
