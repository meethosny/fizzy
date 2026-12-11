# Leave the JSON-RPC body to the transport. This endpoint never uses a session.
class Mcp::ServerController < ActionController::Metal
  def create
    response.headers["Cache-Control"] = "no-store"

    if request.script_name.present? || !Oauth.mcp_resource?(Mcp::Server::RESOURCE)
      self.status = :not_found
    elsif request.origin && request.origin != Mcp::Server::ORIGIN
      self.status = :forbidden
    elsif token = Mcp::Authentication.authenticate(request.authorization)
      self.status, headers, self.response_body = Mcp::Server.call(request.env, token)
      response.headers.merge!(headers)
    else
      self.status = :unauthorized
      challenge = %(Bearer resource_metadata="#{Mcp::Server::ORIGIN}/.well-known/oauth-protected-resource/mcp", scope="read write")
      challenge << ', error="invalid_token"' if request.authorization.present?
      response.headers["WWW-Authenticate"] = challenge
    end
  end
end
