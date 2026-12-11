require "test_helper"

class IdentityTest < ActiveSupport::TestCase
  include ActionMailer::TestHelper

  test "send_magic_link" do
    identity = identities(:david)

    assert_emails 1 do
      magic_link = identity.send_magic_link
      assert_not_nil magic_link
      assert_equal identity, magic_link.identity
    end
  end

  test "email address format validation" do
    invalid_emails = [
      "sam smith@example.com",       # space in local part
      "@example.com",                # missing local part
      "test@",                       # missing domain
      "test",                        # missing @ and domain
      "<script>@example.com",        # angle brackets
      "test@example.com\nX-Inject:" # newline (header injection attempt)
    ]

    invalid_emails.each do |email|
      identity = Identity.new(email_address: email)
      assert_not identity.valid?, "expected #{email.inspect} to be invalid"
      assert identity.errors[:email_address].any?, "expected error on email_address for #{email.inspect}"
    end
  end

  test "allows any email address when no domains are set" do
    assert Identity.allows_email_address?("someone@anywhere.com")
  end

  test "allows only email addresses at the exact allowed domains" do
    with_allowed_email_domains("meriin.com") do
      assert Identity.allows_email_address?("someone@meriin.com")
      assert Identity.allows_email_address?("someone@MERIIN.com")
      assert_not Identity.allows_email_address?("someone@evilmeriin.com")
      assert_not Identity.allows_email_address?("someone@mail.meriin.com")
      assert_not Identity.allows_email_address?("meriin.com@elsewhere.com")
    end
  end

  test "an identity outside the allowed domains cannot be created" do
    with_allowed_email_domains("meriin.com") do
      identity = Identity.new(email_address: "someone@elsewhere.com")

      assert_not identity.valid?
      assert_includes identity.errors[:email_address], "Only @meriin.com email addresses are allowed."
      assert Identity.new(email_address: "someone@meriin.com").valid?
    end
  end

  test "existing identities outside the allowed domains keep working" do
    with_allowed_email_domains("meriin.com") do
      assert identities(:david).valid?
    end
  end

  test "join" do
    identity = identities(:david)
    account = accounts(:initech)

    Current.without_account do
      assert_difference "User.count", 1 do
        identity.join(account)
      end

      user = account.users.find_by!(identity: identity)

      assert_not_nil user
      assert_equal identity, user.identity
      assert_equal identity.email_address, user.name
    end
  end

  test "destroy deactivates users before nullifying identity" do
    identity = identities(:kevin)
    user = users(:kevin)

    assert_predicate user, :active?
    assert_predicate user.accesses, :any?

    identity.destroy!
    user.reload

    assert_nil user.identity_id, "identity should be nullified"
    assert_not_predicate user, :active?
    assert_empty user.accesses, "user accesses should be removed"
  end
end
