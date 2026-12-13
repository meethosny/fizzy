require "test_helper"

class McpEndpointTest < ActionDispatch::IntegrationTest
  include OauthAvailabilityTestHelper

  RESOURCE = "https://mcp.manage.meriin.com/mcp"

  setup do
    @previous = Rails.application.config.x.oauth.mcp_resources
    Rails.application.config.x.oauth.mcp_resources = [ RESOURCE ]
    host! "mcp.manage.meriin.com"
    https!
    @identity = identities(:jz)
    @grant = @identity.access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp), audience: RESOURCE)
  end

  teardown do
    Rails.application.config.x.oauth.mcp_resources = @previous
  end

  test "GET advertises POST only with or without a token" do
    untenanted { get "/mcp" }
    assert_post_only

    untenanted { get "/mcp", headers: { "Authorization" => "Bearer #{@grant.raw_token}" } }
    assert_post_only
  end

  test "DELETE advertises POST only without authentication" do
    untenanted { delete "/mcp" }
    assert_post_only
  end

  test "GET and DELETE are not routed on the API host" do
    host! "manage.meriin.com"
    untenanted { get "/mcp" }
    assert_response :not_found

    untenanted { delete "/mcp" }
    assert_response :not_found
  end

  test "HEAD and account-prefixed MCP requests stay unrouted" do
    untenanted { head "/mcp" }
    assert_response :not_found

    get "/123/mcp"
    assert_response :not_found
  end

  test "challenges missing or invalid credentials and refuses other audiences" do
    rpc token: nil
    assert_response :unauthorized
    assert_equal 'Bearer resource_metadata="https://mcp.manage.meriin.com/.well-known/oauth-protected-resource/mcp", scope="read write"', response.headers["WWW-Authenticate"]

    api = @identity.access_tokens.create!(oauth_client: oauth_clients(:recognized_mcp))
    dynamic = @identity.access_tokens.create!(oauth_client: oauth_clients(:mcp_client), audience: RESOURCE)
    rpc token: dynamic.raw_token
    assert_response :unauthorized

    @grant.update!(account: accounts("37s"))
    client = Oauth::FirstPartyClients.provision_mcp_server!(RESOURCE)
    delegated = Oauth::TokenDelegation.new(client: client, subject_token: @grant.raw_token, api_resource: ->(_) { true }).validate!.mint!
    rpc token: delegated.raw_token
    assert_response :unauthorized
    @grant.update_columns expires_at: 1.minute.ago
    [ "invalid", api.raw_token, identity_access_tokens(:davids_api_token).token, @grant.raw_token ].each do |token|
      rpc token: token
      assert_response :unauthorized
      assert_includes response.headers["WWW-Authenticate"], 'error="invalid_token"'
    end
  end

  test "a grant five seconds from expiry challenges the client to refresh before a tool call" do
    Oauth::FirstPartyClients.provision_mcp_server!(RESOURCE)
    @grant.update_columns expires_at: 5.seconds.from_now
    rpc method: "tools/call", params: { name: "list_accounts", arguments: {} }

    assert_response :unauthorized
    assert_includes response.headers["WWW-Authenticate"], 'error="invalid_token"'
  end

  test "rechecks reviewer admission and revocation on every request" do
    with_oauth_availability(preview: true, reviewer_ids: [ @identity.id ]) do
      rpc
      assert_response :success
    end
    with_oauth_availability(preview: true) do
      rpc
      assert_response :unauthorized
    end
    @grant.destroy!
    rpc
    assert_response :unauthorized
  end

  test "the endpoint and its metadata stay dark without a configured resource" do
    with_oauth_config(mcp_resources: []) do
      rpc
      assert_response :not_found
      untenanted { get "/.well-known/oauth-protected-resource/mcp" }
      assert_response :not_found
    end
  end

  test "refuses foreign origins and is not routed on the API host" do
    rpc headers: { "Origin" => "https://evil.example.org" }
    assert_response :forbidden
    host! "manage.meriin.com"
    rpc
    assert_response :not_found
  end

  test "initializes legacy clients and serves modern discovery without a session" do
    rpc method: "initialize", params: { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "test", version: "1" } }
    assert_response :success
    assert_equal "2025-11-25", response.parsed_body.dig("result", "protocolVersion")
    assert_nil response.headers["Mcp-Session-Id"]

    rpc method: "server/discover", headers: { "MCP-Protocol-Version" => "2026-07-28", "Mcp-Method" => "server/discover" },
      params: { _meta: { "io.modelcontextprotocol/protocolVersion" => "2026-07-28", "io.modelcontextprotocol/clientCapabilities" => {}, "io.modelcontextprotocol/clientInfo" => { name: "test", version: "1" } } }
    assert_response :success
    assert_includes response.parsed_body.dig("result", "supportedVersions"), "2026-07-28"
  end

  private
    def assert_post_only
      assert_response :method_not_allowed
      assert_equal "POST", response.headers["Allow"]
      assert_empty response.body
    end

    def rpc(method: "tools/list", params: {}, token: @grant.raw_token, headers: {})
      headers["Authorization"] = "Bearer #{token}" if token
      headers["Accept"] = "application/json, text/event-stream"
      untenanted { post "/mcp", params: { jsonrpc: "2.0", id: 1, method: method, params: params }, headers: headers, as: :json }
    end
end
