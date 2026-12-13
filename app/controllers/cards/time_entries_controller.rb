class Cards::TimeEntriesController < ApplicationController
  include TimeTracking
  before_action :ensure_admin
  include CardScoped
  before_action :set_entry, only: %i[ edit update destroy ]

  def index
    @entries = @card.time_entries.preload(:user, :editor).order(started_at: :desc, id: :desc)
  end

  def new
    @entry = @card.time_entries.new
  end

  def create
    person = @board.users.find(params.expect(time_entry: [ :user_id ]).fetch(:user_id))
    @entry = @card.time_entries.new(user: person)
    save_correction
  end

  def edit
  end

  def update
    save_correction
  end

  def destroy
    @entry.destroy!
    redirect_to card_time_entries_path(@card), status: :see_other
  end

  private
    def set_entry
      @entry = @card.time_entries.find(params[:id])
    end

    def save_correction
      if @entry.correct(params.expect(time_entry: [ :started_at, :ended_at ]), by: Current.user)
        redirect_to card_time_entries_path(@card), status: :see_other
      else
        render @entry.persisted? ? :edit : :new, status: :unprocessable_entity
      end
    end
end
