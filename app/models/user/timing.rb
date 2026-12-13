module User::Timing
  extend ActiveSupport::Concern

  included do
    has_many :time_entries
  end

  def personal_time_entries
    identity ? TimeEntry.where(user: identity.users) : time_entries
  end

  def running_timer
    personal_time_entries.running.first
  end
end
