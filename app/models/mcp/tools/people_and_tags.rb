class Mcp::Tools::PeopleAndTags < Mcp::Server::Toolset
  tool "list_people_and_tags", "List people and tags. Match people across accounts by email_address, not user ID.",
      access: :read, required: %i[ account ], account: ACCOUNT, cursor: NUMBER, email_address: TEXT do |api, account:, cursor: nil, email_address: nil|
    users = api.request(:users, account: account, page: cursor)
    tags = api.request(:tags, account: account, page: cursor)
    people = users.data.filter_map do |user|
      user.slice(:id, :name, :email_address) if !email_address || user[:email_address]&.casecmp?(email_address)
    end
    { people: people, tags: tags.data.map { |tag| tag.slice(:id, :title) }, cursor: users.cursor || tags.cursor }.compact
  end
end
