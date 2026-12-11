# to_prepare reruns after a development reload, which would otherwise reset the setting to allow everyone.
Rails.application.config.to_prepare do
  Account::JoinCode.allowed_email_domains = ENV.fetch("ALLOWED_EMAIL_DOMAINS", "").split(",").map { |domain| domain.strip.downcase }.compact_blank
end
