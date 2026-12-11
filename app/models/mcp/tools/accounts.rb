class Mcp::Tools::Accounts < Mcp::Server::Toolset
  tool "list_accounts", "List authorized accounts and your user ID in each.", access: :read do |api|
    accounts = api.accounts.map do |entry|
      { account: entry[:slug].delete_prefix("/"), name: entry[:name], user_id: entry.dig(:user, :id) }
    end
    { accounts: accounts }
  end
end
