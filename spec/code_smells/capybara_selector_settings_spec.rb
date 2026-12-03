# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Capybara selector settings" do
  it "finds a button by its aria-label" do
    page = Capybara.string('<button type="button" aria-label="Revoke Sam Second">Revoke</button>')

    found = page.has_button?("Revoke Sam Second")

    expect(found).to be true
  end
end
