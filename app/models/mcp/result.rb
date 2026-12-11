class Mcp::Result
  attr_reader :data, :cursor

  def initialize(status, headers, body)
    case status
    when 204
      @data = { success: true }
    when 200, 201
      json = +""
      body.each { |chunk| json << chunk }
      @data = JSON.parse(json, symbolize_names: true)
      if link = headers["Link"].to_s[/<([^>]+)>; rel="next"/, 1]
        @cursor = link[/[?&]page=(\d+)(?:&|\z)/, 1]&.to_i
      end
    when 401
      raise Mcp::ApiDispatcher::Error, "Reconnect Fizzy to continue."
    when 403
      raise Mcp::ApiDispatcher::Error, "Permission denied. Check account access and write permissions."
    when 404
      raise Mcp::ApiDispatcher::Error, "Not found or inaccessible."
    when 400, 422
      raise Mcp::ApiDispatcher::Error, "Fizzy could not accept these fields."
    when 429
      raise Mcp::ApiDispatcher::Error, "Too many requests. Retry after #{headers["Retry-After"].to_i} seconds."
    else
      raise Mcp::ApiDispatcher::Error, "Fizzy could not complete the request."
    end
  ensure
    body.close if body.respond_to?(:close)
  end

  def page(key, &block)
    { key => data.map(&block), cursor: cursor }.compact
  end
end
