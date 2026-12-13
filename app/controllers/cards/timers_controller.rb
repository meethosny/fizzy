class Cards::TimersController < ApplicationController
  include TimeTracking
  include CardScoped

  def show
    entries = @card.time_entries
    if stale?(etag: [ Current.user, Current.user.role, @card, entries.maximum(:updated_at)&.utc&.iso8601(6), entries.count ])
      render partial: "cards/timers/timer", formats: :html, locals: { card: @card }
    end
  end

  def create
    @card.start_timer(Current.user)
    render_timer
  end

  private
    def render_timer
      respond_to do |format|
        format.turbo_stream do
          render turbo_stream: [
            turbo_stream.update("my_timer", partial: "my/timers/running", locals: { entry: Current.user.running_timer }),
            turbo_stream.replace([ @card, :timer ], partial: "cards/timers/timer", locals: { card: @card, src: card_timer_path(@card) }),
            turbo_stream.replace([ @card, :delete_footer ], partial: "cards/delete_footer", locals: { card: @card })
          ]
        end
        format.html { redirect_to @card, status: :see_other }
      end
    end
end
