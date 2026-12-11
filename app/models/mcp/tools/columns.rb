class Mcp::Tools::Columns < Mcp::Server::Toolset
  tool "list_columns", "List a board's columns in order.", access: :read,
      required: %i[ account board_id ], account: ACCOUNT, board_id: ID do |api, **params|
    api.request(:columns, **params).page(:columns) { |column| column.slice(:id, :name, :color) }
  end

  tool "create_column", "Create a column on a board.", access: :write, required: %i[ account board_id name ],
      account: ACCOUNT, board_id: ID, name: TEXT, color: TEXT do |api, **params|
    api.request(:create_column, **params).data
  end

  tool "update_column", "Change a column name or color.", access: :write, required: %i[ account board_id column_id ],
      account: ACCOUNT, board_id: ID, column_id: ID, name: TEXT, color: TEXT do |api, **params|
    api.request(:update_column, **params).data
  end

  tool "delete_column", "Delete a column.", access: :destructive, required: %i[ account board_id column_id ],
      account: ACCOUNT, board_id: ID, column_id: ID do |api, **params|
    api.request(:delete_column, **params).data
  end
end
