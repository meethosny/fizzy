require "test_helper"

class ActiveSearch::StoreAdapters::SQLiteArabicTest < ActiveSupport::TestCase
  setup do
    @adapter = ActiveSearch::StoreAdapters::SQLiteArabic.new
  end

  test "non-Arabic queries go through SQLite unchanged" do
    sqlite = ActiveSearch::StoreAdapters::Sqlite.new
    [ "AI", "QA", "run", "BC3-IOS-1D8B", '"release notes"', "١٢٣ AND Meriin" ].each do |query|
      assert_equal sqlite.send(:sanitize_fts_query, query), @adapter.send(:sanitize_fts_query, query)
    end
  end

  test "Arabic expansion keeps the filter around every term and quotes operators" do
    query = @adapter.send(:sanitize_fts_query, 'حملة AND Meriin "طلب مراجعة"')
    assert query.start_with?('(("حملة" OR ')
    assert query.end_with?(') AND "AND" AND "Meriin" AND "طلب مراجعة")')
    assert_equal 1, query.scan('"وبالحملة"').size
  end

  test "only one definite prefix is stripped and at least three letters remain" do
    %w[ وبال فبال ولل فلل وكال فكال وال بال فال كال لل ال ].each do |prefix|
      assert_includes @adapter.send(:sanitize_fts_query, "#{prefix}حملة"), '"حملة"'
    end

    assert_not_includes @adapter.send(:sanitize_fts_query, "بحملة"), '"حملة"'
    assert_not_includes @adapter.send(:sanitize_fts_query, "الالبيت"), '"بيت"'
    assert_not_includes @adapter.send(:sanitize_fts_query, "الله"), '"له"'
    assert_not_includes @adapter.send(:sanitize_fts_query, "للون"), '"ون"'
  end
end
