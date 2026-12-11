module Mcp::Authentication
  def self.recognized?(client)
    client&.metadata_document? && Oauth::ClientMetadata.recognized?(client.client_id)
  end

  def self.authenticate(authorization)
    if token = authorization.to_s[/\ABearer +([^\s,]+)\z/i, 1]
      grant = Identity::AccessToken.find_honored(token)
      if grant&.oauth? && !grant.delegated? && grant.audience == Mcp::Server::RESOURCE &&
          grant.expires_at && grant.expires_at >= Oauth::TokenDelegation::MINIMUM_SUBJECT_LIFETIME.from_now &&
          recognized?(grant.oauth_client)
        token
      end
    end
  end
end
