class Mcp::ApiDispatcher
  class Error < StandardError; end

  MAX_PAGES = 20

  # Only these operations can spend the delegated credential. Neither a URL
  # from the client nor a redirect from the API is ever a dispatch target.
  ROUTES = {
    identity: [ :get, "/my/identity" ],
    boards: [ :get, "/boards", %i[ page ] ],
    board: [ :get, "/boards/%{board_id}" ],
    columns: [ :get, "/boards/%{board_id}/columns" ],
    cards: [ :get, "/cards", %i[ page board_ids column_ids card_ids creator_ids assignee_ids tag_ids terms indexed_by sorted_by ] ],
    card: [ :get, "/cards/%{number}" ],
    comments: [ :get, "/cards/%{number}/comments", %i[ page ] ],
    users: [ :get, "/users", %i[ page ] ],
    tags: [ :get, "/tags", %i[ page ] ],
    time_entries: [ :get, "/account/time_entries", %i[ page from to user_id board_id ] ],
    activities: [ :get, "/activities", %i[ page board_ids creator_ids ] ],

    create_board: [ :post, "/boards", %i[ name auto_postpone_period_in_days ], :board ],
    update_board: [ :put, "/boards/%{board_id}", %i[ name auto_postpone_period_in_days ], :board ],
    change_board_access: [ :put, "/boards/%{board_id}", %i[ user_ids ] ],
    delete_board: [ :delete, "/boards/%{board_id}" ],
    create_column: [ :post, "/boards/%{board_id}/columns", %i[ name color ], :column ],
    update_column: [ :put, "/boards/%{board_id}/columns/%{column_id}", %i[ name color ], :column ],
    delete_column: [ :delete, "/boards/%{board_id}/columns/%{column_id}" ],

    create_card: [ :post, "/boards/%{board_id}/cards", %i[ title description image ], :card ],
    update_card: [ :put, "/cards/%{number}", %i[ title description image ], :card ],
    delete_card: [ :delete, "/cards/%{number}" ],
    triage: [ :delete, "/cards/%{number}/triage" ],
    column: [ :post, "/cards/%{number}/triage", %i[ column_id ] ],
    not_now: [ :post, "/cards/%{number}/not_now" ],
    done: [ :post, "/cards/%{number}/closure" ],
    open: [ :delete, "/cards/%{number}/closure" ],
    golden: [ :post, "/cards/%{number}/goldness" ],
    ungolden: [ :delete, "/cards/%{number}/goldness" ],
    assignment: [ :post, "/cards/%{number}/assignments", %i[ assignee_id ] ],
    tagging: [ :post, "/cards/%{number}/taggings", %i[ tag_title ] ],

    create_comment: [ :post, "/cards/%{number}/comments", %i[ body ], :comment ],
    update_comment: [ :put, "/cards/%{number}/comments/%{comment_id}", %i[ body ], :comment ],
    delete_comment: [ :delete, "/cards/%{number}/comments/%{comment_id}" ],
    create_step: [ :post, "/cards/%{number}/steps", %i[ content completed ], :step ],
    update_step: [ :put, "/cards/%{number}/steps/%{step_id}", %i[ content completed ], :step ],
    delete_step: [ :delete, "/cards/%{number}/steps/%{step_id}" ]
  }.freeze

  def initialize(subject_token)
    raise Error, "Token delegation is disabled." unless Oauth::TokenDelegation.enabled?

    client = Oauth::Client.find_by(protected_resource: Mcp::Server::RESOURCE)
    raise Error, "Provision the Fizzy MCP client first." unless client&.fronts?(Mcp::Server::RESOURCE)
    raise Error, "OAuth issuance is paused." unless Oauth::Availability.issuance_enabled?(client.client_id)

    delegation = Oauth::TokenDelegation.new(client: client, subject_token: subject_token,
      api_resource: Mcp::Server::ISSUER.method(:==), allow_all_accounts: true)
    @token = delegation.validate!.mint!.raw_token
  rescue Oauth::TokenDelegation::Refusal
    raise Error, "Unable to delegate access. Reconnect Fizzy."
  end

  def accounts
    @accounts ||= request(:identity).data.fetch(:accounts).select { |entry| entry.dig(:user, :active) }
  end

  def membership(account)
    raise Error, "Expected a decimal account." unless account.to_s.match?(/\A[0-9]+\z/)

    accounts.find { |entry| entry[:slug] == "/#{account}" } || raise(Error, "Account not available to this connection.")
  end

  def request(operation, account: nil, **params)
    method, template, fields, root = ROUTES.fetch(operation)
    prefix = membership(account).fetch(:slug) unless operation == :identity
    path = template.gsub(/%\{(\w+)\}/) do
      key = Regexp.last_match(1).to_sym
      value = params.fetch(key).to_s
      pattern = key == :number ? /\A[0-9]+\z/ : /\A[0-9a-z]{25}\z/
      raise Error, "Invalid #{key}." unless value.match?(pattern)
      Rack::Utils.escape_path(value)
    end

    attributes = params.slice(*fields).compact
    attributes = { root => attributes } if root
    attributes[:board] = { all_access: false } if operation == :change_board_access
    dispatch(method, "#{prefix}#{path}.json", attributes)
  end

  def records(operation, **params)
    return enum_for(:records, operation, **params) unless block_given?

    page = nil
    MAX_PAGES.times do
      result = request(operation, **params, page: page)
      result.data.each { |record| yield record }
      page = result.cursor
      return unless page
    end

    # A partial list could drop board members or let a retry create a duplicate.
    raise Error, "Reached the page limit while checking #{operation}."
  end

  private
    # Enter through the account middleware and router inside the running
    # executor. Re-entering Rails.application would complete the outer
    # executor, clearing its Current and releasing its connections.
    def dispatch(method, path, params)
      options = { method: method.to_s.upcase, "HTTP_ACCEPT" => "application/json", "HTTP_AUTHORIZATION" => "Bearer #{@token}" }
      if method == :get
        options[:params] = params
      else
        options["CONTENT_TYPE"] = "application/json"
        options[:input] = params.to_json
      end
      env = Rack::MockRequest.env_for(Mcp::Server::ISSUER + path, options)
      env.merge!(Rails.application.env_config)
      ActionDispatch::Request.new(env).routes = Rails.application.routes

      Current.set(session: nil, account: nil, identity: nil, user: nil, access_token: nil,
          http_method: nil, request_id: nil, user_agent: nil, ip_address: nil, referrer: nil) do
        Mcp::Result.new(*AccountSlug::Extractor.new(Rails.application.routes).call(env))
      end
    rescue ActiveRecord::RecordNotFound
      raise Error, "Not found or inaccessible."
    rescue ActiveRecord::RecordInvalid, ActionController::ParameterMissing
      raise Error, "Fizzy could not accept these fields."
    end
end
