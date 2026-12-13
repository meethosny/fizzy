class Cards::Timers::StopsController < Cards::TimersController
  def create
    @card.stop_timer(Current.user)
    render_timer
  end
end
