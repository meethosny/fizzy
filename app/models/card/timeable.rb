module Card::Timeable
  extend ActiveSupport::Concern

  included do
    has_many :time_entries, dependent: :destroy
  end

  def start_timer(user)
    user.identity.with_lock do
      lock!
      if active? && user.reload.active? && user.account_id == account_id
        running = user.running_timer
        unless running&.card_id == id
          now = Time.current.change(usec: 0)
          running&.end_timer(at: now)
          touch_last_active_at
          time_entries.create!(user: user, started_at: now)
        end
      end
    end
  end

  def pause_timer(user)
    user.identity.with_lock do
      time_entries.running.find_by(user: user)&.end_timer
    end
  end

  def stop_timer(user)
    user.identity.with_lock do
      entries = time_entries.where(user: user)
      if running = entries.running.first
        running.end_timer(stopped: true)
      elsif latest = entries.order(ended_at: :desc, id: :desc).first
        latest.update!(stopped: true) unless latest.stopped?
      end
    end
  end

  def timer_state(user)
    TimeEntry.state(time_entries.where(user: user))
  end

  def recorded_seconds(user = nil)
    (user ? time_entries.where(user: user) : time_entries).sum(&:seconds)
  end
end
