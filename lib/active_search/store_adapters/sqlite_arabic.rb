class ActiveSearch::StoreAdapters::SQLiteArabic < ActiveSearch::StoreAdapters::Sqlite
  ARABIC_LETTER = /[\p{Arabic}&&\p{L}]/
  DEFINITE_PREFIXES = %w[ وبال فبال ولل فلل وكال فكال وال بال فال كال لل ال ]
  PREFIXES = DEFINITE_PREFIXES + %w[ و ب ل ف ك وب ول فب فل ]

  private
    def sanitize_fts_query(query)
      return super unless query.match?(ARABIC_LETTER)

      terms = query.scan(/"[^"]*"|[^\s"]+/).map do |term|
        if term.start_with?('"')
          term
        elsif term.match?(ARABIC_LETTER)
          "(" + variants(term).map { |word| %("#{word}") }.join(" OR ") + ")"
        else
          %("#{term}")
        end
      end

      # Keep the entire conjunction inside the FTS5 column filter.
      "(#{terms.join(" AND ")})"
    end

    def variants(word)
      stems = [ word ]
      if prefix = DEFINITE_PREFIXES.find { |candidate| word.start_with?(candidate) }
        rest = word.delete_prefix(prefix)
        candidates = [ rest ]
        candidates << "ل#{rest}" if prefix.end_with?("لل")
        stems = candidates.select { |stem| stem.scan(ARABIC_LETTER).size >= 3 }.presence || stems
      end

      [ word, *stems, *PREFIXES.product(stems).map(&:join) ].uniq
    end
end
