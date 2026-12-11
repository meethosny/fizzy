require "test_helper"

class Account::ImportsControllerTest < ActionDispatch::IntegrationTest
  test "show explains an import refused for email addresses outside the allowed domains" do
    sign_in_as :david
    import = Account::Import.create!(account: accounts("37s"), identity: identities(:david), status: :failed, failure_reason: :disallowed_email_domain)

    with_allowed_email_domains("meriin.com") do
      get account_import_path(import)
    end

    assert_response :success
    assert_match "Only @meriin.com email addresses are allowed.", response.body
  end
end
