require "rails_helper"

RSpec.describe "cdp_intercept", type: :system do
  it "lets a request that matches no pattern reach a later intercept" do
    reached = nil

    cdp_intercept("no_such_path") { |request| request.continue }
    cdp_intercept("search_index") { |request| reached = request; request.continue }

    visit "/docs"

    expect(page).to have_link("Notifications")
    Timeout.timeout(Capybara.default_max_wait_time) { sleep 0.05 until reached }
    expect(reached.url).to include("search_index")
  end

  it "continues a held request when its callback raises" do
    seen = nil

    cdp_intercept("search_index") do |request|
      seen = request
      raise "callback failed"
    end

    visit "/docs"

    Timeout.timeout(Capybara.default_max_wait_time) { sleep 0.05 until seen&.status?(:continued) }
    expect(seen.status).to eq(:continued)
  end
end
