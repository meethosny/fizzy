class Account::TimeEntriesController < ApplicationController
  before_action :require_owner_delegation

  def index
    from = cairo_date(:from)
    to = cairo_date(:to)
    return head :bad_request if from > to

    @report = Account::TimeReport.new(Current.account, viewer: Current.user, from: from, to: to,
      user_id: params[:user_id], board_id: params[:board_id])
    set_page_and_extract_portion_from @report.entries
  rescue Date::Error
    head :bad_request
  end

  private
    def require_owner_delegation
      token = Current.access_token
      unless request.format.json? && Current.user.owner? && token&.delegated_from && token.oauth_client&.fronts?(Mcp::Server::RESOURCE)
        head :forbidden
      end
    end

    def cairo_date(key)
      date = params.expect(key).to_s
      raise Date::Error unless date.match?(/\A\d{4}-\d{2}-\d{2}\z/)
      Date.iso8601(date)
    end
end
