class My::Timers::StopsController < My::TimersController
  def create
    end_timer(stopped: true)
  end
end
