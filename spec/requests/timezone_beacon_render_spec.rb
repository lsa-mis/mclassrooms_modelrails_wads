# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Timezone beacon on authenticated pages", type: :request do
  def beacon_selector
    "[data-controller~='timezone-beacon']"
  end

  it "renders for a user whose timezone is unset, so the browser can fill it in" do
    user = create(:user)
    user.create_preferences!(timezone: nil)
    sign_in(user)

    get workspaces_path

    expect(Capybara.string(response.body)).to have_css(beacon_selector, visible: :all)
  end

  it "stays off the page once a timezone is set, so a visit sends no PATCH" do
    user = create(:user)
    user.create_preferences!(timezone: "Europe/London")
    sign_in(user)

    get workspaces_path

    expect(Capybara.string(response.body)).to have_no_css(beacon_selector, visible: :all)
  end
end
