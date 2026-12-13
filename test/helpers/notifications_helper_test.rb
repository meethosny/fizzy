require "test_helper"

class NotificationsHelperTest < ActionView::TestCase
  test "a move isolates Arabic names only in the HTML body" do
    notification = notifications(:logo_assignment_kevin)
    event = notification.source
    notification.card.title = "حملة Meriin"
    event.creator.name = "أحمد"
    event.action = "card_triaged"
    event.particulars = { "particulars" => { "column" => "مراجعة" } }

    assert_equal "Moved to <bdi>مراجعة</bdi> by <bdi>أحمد</bdi>", event_notification_body_html(event)
    assert_equal "Moved to مراجعة by أحمد", event_notification_body(event)

    payload = Notification::EventPayload.new(notification)
    assert_equal "حملة Meriin", payload.title
    assert_equal "Moved to مراجعة by أحمد", payload.body
  end

  test "HTML escapes each assignee and the creator" do
    users(:jz).update_column(:name, "عمر & علي")
    assert_equal "Assigned to <bdi>عمر &amp; علي</bdi>", event_notification_body_html(events(:logo_assignment_jz))

    event = events(:logo_published)
    event.creator.name = "عمر & علي"
    assert_equal "Added by <bdi>عمر &amp; علي</bdi>", event_notification_body_html(event)
  end
end
