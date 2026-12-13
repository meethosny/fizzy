class TimeEntry < ApplicationRecord
  LIMIT = 8.hours

  belongs_to :account, default: -> { card.account }
  belongs_to :card
  belongs_to :user
  belongs_to :editor, class_name: "User", optional: true

  validates :started_at, presence: true
  validates :ended_at, presence: true, comparison: { greater_than: :started_at }, on: :correction
  validate :no_overlap, on: :correction

  after_commit :broadcast_timer, on: %i[ create destroy ], if: :running?
  after_update_commit -> { broadcast_timer }, if: -> { saved_change_to_ended_at?(from: nil) }

  scope :running, -> { where(ended_at: nil) }

  def self.pause_all_overdue
    failures = {}
    running.where(started_at: ..LIMIT.ago).find_each do |entry|
      entry.end_timer
    rescue => error
      failures[entry.id] = error
    end

    raise "Could not pause #{failures.size} timers: #{failures.first(10).inspect}" if failures.any?
  end

  def self.state(entries)
    if entries.any?(&:running?)
      :running
    elsif latest = entries.max_by { |entry| [ entry.ended_at, entry.id ] }
      latest.stopped? ? :finished : :paused
    else
      :idle
    end
  end

  def running?
    ended_at.nil?
  end

  def seconds(at: Time.current)
    ((ended_at || [ at, started_at + LIMIT ].min) - started_at).to_i
  end

  def ending(at: Time.current.change(usec: 0), stopped: false)
    deadline = started_at + LIMIT
    { ended_at: [ at, deadline ].min, auto_paused: at >= deadline, stopped: stopped && at < deadline }
  end

  def end_timer(at: Time.current.change(usec: 0), stopped: false)
    transaction do |transaction|
      changes = ending(at: at, stopped: stopped)
      if TimeEntry.running.where(account_id: account_id, id: id).update_all(**changes, updated_at: Time.current) == 1
        card.touch_last_active_at
        identity = user.identity
        transaction.after_commit { broadcast_timer(identity) }
        true
      end
    end
  end

  def correct(attributes, by:)
    (user.identity || user).with_lock do
      lock! if persisted?
      entries = card.time_entries.where(user: user)
      latest = entries.order(ended_at: :desc, id: :desc).first unless entries.running.exists?

      assign_attributes(attributes)
      self.stopped = true if latest&.stopped? && ended_at && ended_at >= latest.ended_at
      self.editor = by
      self.edited_at = Time.current
      self.auto_paused = false
      save(context: :correction)
    end
  end

  private
    def no_overlap
      if started_at && ended_at
        others = user.personal_time_entries.where.not(id: id).where(started_at: ...ended_at)
        if others.where("ended_at IS NULL OR ended_at > ?", started_at).exists?
          errors.add(:base, "This overlaps another time entry for this person.")
        end
      end
    end

    def broadcast_timer(identity = user&.identity)
      if identity
        entry = TimeEntry.running.where(user: identity.users).first
        broadcast_update_to [ identity, :timer ], target: "my_timer", partial: "my/timers/running", locals: { entry: entry }
      end
    end
end
