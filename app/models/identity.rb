class Identity < ApplicationRecord
  include Joinable, Transferable

  has_passkeys name: :email_address, display_name: -> { Current.user&.name || email_address }

  has_many :access_tokens, dependent: :destroy
  has_many :magic_links, dependent: :destroy
  has_many :sessions, dependent: :destroy
  has_many :users, dependent: :nullify
  has_many :accounts, through: :users

  has_one_attached :avatar, dependent: :purge_later

  before_destroy :deactivate_users, prepend: true

  validates :email_address, format: { with: URI::MailTo::EMAIL_REGEXP }
  validate :email_address_domain_must_be_allowed, on: :create
  normalizes :email_address, with: ->(value) { value.strip.downcase.presence }

  # Empty allows any address; otherwise only addresses at these exact domains get an identity,
  # whichever path creates it (signup, join link, email change, account import).
  cattr_accessor :allowed_email_domains, default: []

  class << self
    def allows_email_address?(email_address)
      allowed_email_domains.empty? || allowed_email_domains.include?(email_address.to_s.strip.split("@").last.to_s.downcase)
    end

    def email_domain_restriction_message
      domains = allowed_email_domains.map { |domain| "@#{domain}" }
      "Only #{domains.to_sentence(two_words_connector: " or ", last_word_connector: ", or ")} email addresses are allowed."
    end
  end

  def send_magic_link(**attributes)
    attributes[:purpose] = attributes.delete(:for) if attributes.key?(:for)

    magic_links.create!(attributes).tap do |magic_link|
      MagicLinkMailer.sign_in_instructions(magic_link).deliver_later
    end
  end

  def users_with_active_accounts
    users.joins(:account).merge(Account.active).includes(:account)
  end

  def close_remote_connections(reconnect: false)
    users.find_each { |user| user.close_remote_connections(reconnect:) }
  end

  private
    def deactivate_users
      users.find_each(&:deactivate)
    end

    def email_address_domain_must_be_allowed
      errors.add(:email_address, self.class.email_domain_restriction_message) unless self.class.allows_email_address?(email_address)
    end
end
