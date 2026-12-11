class Mcp::ProtectedResourceMetadataController < Oauth::BaseController
  allow_any_user_agent

  allow_unauthenticated_access

  before_action :require_acceptance_enabled

  def show
    if Oauth.mcp_resource?(Mcp::Server::RESOURCE)
      render json: {
        resource: Mcp::Server::RESOURCE,
        authorization_servers: [ Mcp::Server::ISSUER ],
        bearer_methods_supported: %w[ header ],
        scopes_supported: %w[ read write ]
      }
    else
      head :not_found
    end
  end
end
