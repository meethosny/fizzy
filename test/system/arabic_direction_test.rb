require "application_system_test_case"

class ArabicDirectionTest < ApplicationSystemTestCase
  include ActionView::RecordIdentifier

  test "saved paragraphs and code keep their own direction after reload" do
    card = cards(:layout)
    card.update! description: "<p>تم الإطلاق</p><p>Review</p><p>راجع <code>user.save!</code></p><pre><code>puts :hello</code></pre>"
    sign_in_as(users(:david))
    visit card_url(card)
    page.refresh

    within ".card__description" do
      assert_equal %w[ rtl ltr rtl ], all("p", count: 3).map { |paragraph| direction_of(paragraph) }
      assert_equal "ltr", direction_of(find("pre"))
      assert_equal "ltr", direction_of(find("p code"))
    end
  end

  test "an English item aligns left while Arabic list markers stay right" do
    card = cards(:layout)
    card.update! description: "<ul><li>العربية</li><li>English</li></ul>"
    sign_in_as(users(:david))
    visit card_url(card)

    arabic, english = all(".card__description li", count: 2)
    [ arabic, english ].each do |item|
      assert_equal "rtl", page.evaluate_script("getComputedStyle(arguments[0], '::marker').direction", item)
    end

    assert_in_delta edge_of(arabic, "right"), text_edge_of(arabic, "right"), 1
    assert_in_delta edge_of(english, "left"), text_edge_of(english, "left"), 1
  end

  test "a real leading mention does not set the direction of a saved comment" do
    mention = ActionText::Attachment.from_attachable(users(:kevin)).to_html
    comment = comments(:layout_overflowing_david)
    comment.update! body: "<p>#{mention} راجع الحملة</p>"
    sign_in_as(users(:david))
    visit card_url(comment.card)

    within "#comment_#{comment.id}" do
      assert_selector "p action-text-attachment", text: users(:kevin).first_name
      assert_equal "rtl", direction_of(find("p", text: "راجع الحملة"))
    end
  end

  test "typing Arabic after a real mention in Lexxy stays left-to-right until saved" do
    mention = ActionText::Attachment.from_attachable(users(:kevin)).to_html
    comment = comments(:layout_overflowing_david)
    comment.update! body: "<p>#{mention} </p>"
    sign_in_as(users(:david))
    visit card_url(comment.card)

    within "#comment_#{comment.id}" do
      find(".comment__edit", visible: :all).execute_script("this.click()")
      editor = find("lexxy-editor [contenteditable=true]")
      assert_selector "p action-text-attachment", text: users(:kevin).first_name
      editor.send_keys :end, " راجع الحملة"
      # Known limit accepted by the owner: Lexxy reads the mention name as the first letter while typing;
      # the saved view isolates the mention and shows the paragraph right-to-left.
      assert_equal "ltr", direction_of(find("p", text: "راجع الحملة"))
    end
  end

  test "titles follow the first letter on the board and card" do
    card = cards(:buy_domain)
    card.update_column :title, "تم إطلاق حملة Meriin اليوم."
    sign_in_as(users(:david))
    visit board_url(card.board)
    assert_equal "rtl", direction_of(find("h3.card__title", text: card.title))

    visit card_url(card)
    heading = find("h1.card__title", text: card.title)
    assert_equal "rtl", direction_of(heading)
    assert_in_delta edge_of(heading, "right"), edge_of(heading.find("a"), "right"), 1

    english = cards(:layout)
    english.update_column :title, "Please review حملة رمضان before Thursday."
    visit card_url(english)
    assert_equal "ltr", direction_of(find("h1.card__title", text: english.title))
  end

  test "Arabic step text stays beside the checkbox" do
    card = cards(:layout)
    step = card.steps.create!(content: "راجع الحملة")
    sign_in_as(users(:david))
    visit card_url(card)

    within "#step_#{step.id}" do
      row = find(".step")
      box = find(".checkbox")
      text = find(".step__content")
      assert_equal "ltr", direction_of(row)
      assert_equal "rtl", direction_of(text)
      gap = page.evaluate_script("parseFloat(getComputedStyle(arguments[0]).columnGap)", row)
      assert_in_delta edge_of(row, "left"), edge_of(box, "left"), 1
      distance = text_edge_of(text, "left") - edge_of(box, "right")
      assert_includes 0..(gap + 1), distance
    end
  end

  test "Arabic board and column names leave column order unchanged" do
    board = boards(:writebook)
    column = columns(:writebook_triage)
    board.update! name: "التسويق"
    column.update! name: "مراجعة"
    sign_in_as(users(:david))
    visit board_url(board)

    assert_equal "rtl", direction_of(find(".header__title span", text: board.name))
    assert_equal "ltr", direction_of(find(".card-columns"))
    assert_equal board.columns.sorted.map { |item| dom_id(item) }, all(".cards--doing", count: board.columns.size).map { |item| item[:id] }
    title = find(".is-collapsed .cards__expander-title span", text: column.name)
    assert_equal "rtl", direction_of(title)
    assert_equal "vertical-rl", page.evaluate_script("getComputedStyle(arguments[0]).writingMode", title)
    title.click
    assert_equal "rtl", direction_of(find(".is-expanded .cards__expander-title span", text: column.name))

    find(".cards__new-column > button").click
    input = find(".cards__new-column input[name='column[name]']")
    input.send_keys "م"
    assert_equal "rtl", direction_of(input)
  end

  test "search keeps card numbers before isolated titles and directs comment excerpts" do
    Current.user = users(:david)
    card = boards(:writebook).cards.create!(creator: users(:david), title: "الحملة الجديدة", status: :published)
    card.comments.create!(creator: users(:david), body: "والحملة مستمرة")
    sign_in_as(users(:david))
    visit search_url(q: "حملة")

    assert_selector ".search__title", text: "# #{card.number} الحملة الجديدة", count: 2
    title = find(".search__title", text: card.title, match: :first)
    assert_equal "ltr", direction_of(title)
    assert_equal "rtl", direction_of(title.find("bdi"))
    assert_selector ".search__title bdi mark", text: "الحملة"
    assert_equal "rtl", direction_of(find(".search__excerpt--comment > div", text: "والحملة مستمرة"))
  end

  private
    def direction_of(element)
      page.evaluate_script("getComputedStyle(arguments[0]).direction", element)
    end

    def edge_of(element, side)
      page.evaluate_script("arguments[0].getBoundingClientRect()[arguments[1]]", element, side)
    end

    def text_edge_of(element, side)
      page.evaluate_script(<<~JS, element, side)
        ((element, side) => {
          const range = document.createRange()
          range.selectNodeContents(element)
          return range.getBoundingClientRect()[side]
        })(arguments[0], arguments[1])
      JS
    end
end
