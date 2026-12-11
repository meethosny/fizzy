class Mcp::Tools::Steps < Mcp::Server::Toolset
  tool "create_step", "Add a checklist step.", access: :write, required: %i[ account number content ],
      **CARD, content: TEXT, completed: BOOLEAN do |api, **params|
    api.request(:create_step, **params).data
  end

  tool "update_step", "Edit a step or set its completion state.", access: :write, required: %i[ account number step_id ],
      **CARD, step_id: ID, content: TEXT, completed: BOOLEAN do |api, **params|
    api.request(:update_step, **params).data
  end

  tool "delete_step", "Delete a checklist step.", access: :destructive, required: %i[ account number step_id ],
      **CARD, step_id: ID do |api, **params|
    api.request(:delete_step, **params).data
  end
end
