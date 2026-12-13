class My::TimersController < ApplicationController
  include TimeTracking

  def show
    render :show, formats: :html, layout: false
  end

  private
    def end_timer(stopped: false)
      Current.user.time_entries.running.find_by(id: params.expect(:entry_id))&.end_timer(stopped: stopped)

      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: turbo_stream.update("my_timer", partial: "my/timers/running", locals: { entry: Current.user.running_timer })
        end
        format.html { redirect_back_or_to root_path, status: :see_other }
      end
    end
end
