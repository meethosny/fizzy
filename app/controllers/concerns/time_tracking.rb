module TimeTracking
  extend ActiveSupport::Concern

  included do
    before_action :require_time_tracking_session
  end

  private
    def require_time_tracking_session
      if Current.access_token
        head :forbidden
      elsif !time_tracking_formats.include?(request.format.symbol)
        head :not_acceptable
      end
    end

    def time_tracking_formats
      %i[ html turbo_stream ]
    end
end
