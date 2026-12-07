module TurboStreamRequestHelpers
  def stream_headers = { "Accept" => "text/vnd.turbo-stream.html" }

  def stream_targets = response.body.scan(/<turbo-stream action="(?:replace|append)" target="([^"]+)"/).flatten
end

RSpec.configure do |config|
  config.include TurboStreamRequestHelpers, type: :request
end
