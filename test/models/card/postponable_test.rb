require "test_helper"

class Card::PostponableTest < ActiveSupport::TestCase
  setup do
    Current.session = sessions(:david)
  end

  test "check the postponed status of a card" do
    card = cards(:logo)

    assert_not card.postponed?
    assert card.active?

    card.postpone
    assert card.postponed?
    assert_not card.active?
  end

  test "postpone and resume a card" do
    card = cards(:text)

    assert_changes -> { card.reload.postponed? }, to: true do
      assert_difference -> { card.events.count }, +1 do
        card.postpone
      end
    end

    assert_equal users(:david), card.not_now.user
    assert card.events.last.action.card_postponed?

    assert_changes -> { card.reload.postponed? }, to: false do
      card.resume
    end
  end

  test "auto_postpone a card" do
    card = cards(:text)

    assert_changes -> { card.reload.postponed? }, to: true do
      assert_difference -> { card.events.count }, +1 do
        card.auto_postpone
      end
    end

    assert card.events.last.action.card_auto_postponed?
  end

  test "scopes" do
    logo = cards(:logo)
    text = cards(:text)

    logo.postpone

    assert_includes Card.postponed, logo
    assert_not_includes Card.postponed, text

    assert_includes Card.active, text
    assert_not_includes Card.active, logo
  end

  test "manual and automatic postponement pause timers but recent work delays postponement" do
    card = cards(:logo)
    card.start_timer(Current.user)
    card.postpone
    assert_equal :paused, card.timer_state(Current.user)
    card.resume
    card.start_timer(Current.user)
    Card.auto_postpone_all_due
    assert_equal :running, card.timer_state(Current.user)
    card.update!(last_active_at: 1.day.ago - card.auto_postpone_period)
    Card.auto_postpone_all_due
    assert_equal :paused, card.timer_state(Current.user)
  end
end
