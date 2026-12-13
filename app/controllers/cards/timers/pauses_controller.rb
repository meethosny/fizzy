class Cards::Timers::PausesController < Cards::TimersController
  def create
    @card.pause_timer(Current.user)
    render_timer
  end
end
