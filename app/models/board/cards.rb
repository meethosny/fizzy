module Board::Cards
  extend ActiveSupport::Concern

  included do
    has_many :cards, dependent: :destroy
    has_many :time_entries, through: :cards

    after_update_commit -> { cards.touch_all }, if: :saved_change_to_name?
  end
end
