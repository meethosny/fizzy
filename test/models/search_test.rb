require "test_helper"

class SearchTest < ActiveSupport::TestCase
  include SearchTestHelper

  test "validation keeps Arabic letters, marks, digits and English" do
    [ "حملة", "حملة Meriin", "حَمْلة ١٢٣" ].each do |terms|
      query = Search::Query.wrap(terms)
      assert_predicate query, :valid?
      assert_equal terms, query.terms
    end
  end

  test "SQLite matches attached Arabic prefixes in both directions" do
    skip if sharded_search?

    cards = %w[ حملة الحملة والحملة بالحملة للحملة وبالحملة بحملة ].map { |word| publish(word) }
    %w[ حملة الحملة والحملة بالحملة ].each do |query|
      assert_equal cards.sort, @user.search(query).results.to_a.sort
    end
    assert_equal [ cards.last ], @user.search("بحملة").results.to_a
  end

  test "SQLite requires every term and keeps phrases exact" do
    skip if sharded_search?

    arabic = publish("بالحملة والمراجعة")
    mixed = publish("والحملة Meriin")
    exact = publish("حملة مراجعة")
    publish("حملة")
    publish("Meriin")
    reversed = publish("مراجعة حملة")

    assert_equal [ exact ], @user.search('"حملة مراجعة"').results.to_a
    assert_equal [ arabic, exact, reversed ].sort, @user.search("حملة مراجعة").results.to_a.sort
    assert_equal [ mixed ], @user.search("حملة Meriin").results.to_a
    assert_equal [ mixed ], @user.search("Meriin حملة").results.to_a
    assert_empty @user.search("حملة AND Meriin").results.to_a
  end

  test "SQLite preserves initial letters and restores contracted lam" do
    skip if sharded_search?

    %w[ ولد بيت لون لوحة فريق ].each do |word|
      assert_equal [ publish("ال#{word}") ], @user.search(word).results.to_a
    end

    color = publish("لون")
    panel = publish("لوحة")
    assert_includes @user.search("للون").results, color
    assert_includes @user.search("للوحة").results, panel
    publish("الكرة")
    publish("له")
    assert_empty @user.search("فكرة").results.to_a
    assert_empty @user.search("الله").results.to_a
  end

  test "Arabic search through mentions and filters respects publication and access" do
    skip if sharded_search?

    card = publish("الحملة")
    @board.cards.create!(title: "الحملة", creator: @user, status: "drafted")
    other = User.create!(name: "Other", account: @account)
    hidden = Board.create!(name: "Hidden", account: @account, creator: other)
    hidden.cards.create!(title: "الحملة", creator: other, status: "published")

    assert_equal [ card ], Card.mentioning("حملة", user: @user).to_a
    assert_equal [ card ], @user.filters.new(terms: [ "حملة" ], indexed_by: "all").cards.to_a
  end

  test "SQLite still finds short English words and stems" do
    skip if sharded_search?

    card = publish("AI QA running")
    %w[ AI QA run ].each do |query|
      assert_equal [ card ], @user.search(query).results.to_a
    end
  end

  test "unpublishing removes a card already in the index" do
    card = @board.cards.create!(title: "reversible kestrelword", creator: @user, status: "published")
    assert_equal 1, @user.search("kestrelword").results.to_a.size, "precondition: published card is searchable"

    card.update!(status: "drafted")

    assert_empty @user.reload.search("kestrelword").results.to_a,
      "a card unpublished after indexing should leave the index"
  end

  test "search" do
    # Search cards and comments
    card = @board.cards.create!(title: "layout design", creator: @user, status: "published")
    comment_card = @board.cards.create!(title: "Some card", creator: @user, status: "published")
    comment_card.comments.create!(body: "overflowing text", creator: @user)

    results = @user.search("layout").results
    assert results.find { |it| it.is_a?(Card) && it.id == card.id }

    results = @user.search("overflowing").results
    assert results.find { |it| it.is_a?(Comment) && it.card_id == comment_card.id }

    # Drafted cards are excluded from search results
    drafted_card = @board.cards.create!(title: "drafted searchable content", creator: @user, status: "drafted")
    results = @user.search("drafted").results
    assert_not results.find { |it| it.is_a?(Card) && it.id == drafted_card.id }

    # Don't include inaccessible boards
    other_user = User.create!(name: "Other User", account: @account)
    inaccessible_board = Board.create!(name: "Inaccessible Board", account: @account, creator: other_user)
    accessible_card = @board.cards.create!(title: "searchable content", creator: @user, status: "published")
    inaccessible_card = inaccessible_board.cards.create!(title: "searchable content", creator: other_user, status: "published")

    results = @user.search("searchable").results
    card_ids = results.map { |r| r.is_a?(Card) ? r.id : r.card_id }
    assert_includes card_ids, accessible_card.id
    assert_not_includes card_ids, inaccessible_card.id

    # Empty board_ids returns no results. The term has to be one the account does match,
    # or this passes with the board filter gone.
    user_without_access = User.create!(name: "No Access User", account: @account)
    assert_empty user_without_access.board_ids, "precondition: the user reaches no board"
    assert_not_empty @user.search("searchable").results, "control: the term matches for a user who can see the boards"
    assert_empty user_without_access.search("searchable").results
  end

  test "results come back newest first" do
    oldest = @board.cards.create!(title: "chronology marker", creator: @user, status: "published", created_at: 3.days.ago)
    middle = @board.cards.create!(title: "chronology marker", creator: @user, status: "published", created_at: 2.days.ago)
    newest = @board.cards.create!(title: "chronology marker", creator: @user, status: "published", created_at: 1.day.ago)

    assert_equal [ newest, middle, oldest ].map(&:id), @user.search("chronology").results.map(&:id)
  end

  test "search for hyphenated strings" do
    card = @board.cards.create!(title: "BC3-IOS-1D8B", creator: @user, status: "published")

    results = @user.search("BC3-IOS-1D8B").results
    assert results.find { |it| it.is_a?(Card) && it.id == card.id }
  end

  test "a hyphenated term matches its parts together, not each part alone" do
    card = @board.cards.create!(title: "BC3-IOS-1D8B", creator: @user, status: "published")
    @board.cards.create!(title: "BC3-ANDROID-77XQ", creator: @user, status: "published")
    @board.cards.create!(title: "1D8B seen on IOS in BC3", creator: @user, status: "published")

    assert_equal [ card ], @user.search("BC3-IOS-1D8B").results.to_a
    assert_equal [ card ], Card.mentioning("BC3-IOS-1D8B", user: @user).to_a
  end

  test "a quoted phrase matches its words together" do
    card = @board.cards.create!(title: "release notes draft", creator: @user, status: "published")
    @board.cards.create!(title: "notes on the release", creator: @user, status: "published")

    assert_equal [ card ], @user.search(%("release notes")).results.to_a
  end

  test "words split by a non-breaking space stay separate words" do
    card = @board.cards.create!(title: "release draft notes", creator: @user, status: "published")

    assert_equal [ card ], @user.search("release\u00A0notes").results.to_a
  end

  test "words split by a zero-width space stay separate words" do
    card = @board.cards.create!(title: "release draft notes", creator: @user, status: "published")

    assert_equal [ card ], @user.search("release\u200Bnotes").results.to_a
  end

  test "mentioning is not capped by the default search limit" do
    30.times { |i| @board.cards.create!(title: "capped card #{i}", creator: @user, status: "published") }

    assert_operator Rails.application.config.active_search.default_limit, :<, 30,
      "this test only bites above the default limit"
    assert_equal 30, Card.mentioning("capped", user: @user).distinct.count
  end

  test "search_relation returns a relation Card.mentioning can compose" do
    card = @board.cards.create!(title: "composable haggis", creator: @user, status: "published")

    relation = @user.search_relation("haggis")
    assert_kind_of ActiveRecord::Relation, relation
    assert_match(/\Asearch_records/, relation.model.table_name)
    assert_kind_of ActiveRecord::Relation, relation.except(:select, :order)

    table = relation.model.table_name
    merged = Card.joins("INNER JOIN #{table} ON #{table}.card_id = cards.id")
                 .merge(relation.except(:select, :order))
    assert_includes merged, card
  end

  private
    def publish(title)
      @board.cards.create!(title: title, creator: @user, status: "published")
    end
end
