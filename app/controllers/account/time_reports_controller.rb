class Account::TimeReportsController < ApplicationController
  include TimeTracking
  before_action :ensure_admin

  def show
    @month = params[:month].presence || Account::TimeReport::CAIRO.today.strftime("%Y-%m")
    return head :bad_request unless @month.is_a?(String) && @month.match?(/\A\d{4}-\d{2}\z/)

    from = Date.iso8601("#{@month}-01")
    @report = Account::TimeReport.new(Current.account, viewer: Current.user, from: from, to: from.end_of_month)

    respond_to do |format|
      format.html
      format.csv { send_data @report.to_csv, type: "text/csv; charset=utf-8", filename: "time-#{@month}.csv" }
    end
  rescue Date::Error
    head :bad_request
  end

  private
    def time_tracking_formats
      %i[ html csv ]
    end
end
