# frozen_string_literal: true

require "rails_helper"

# Preset cards said Solo-default and Single-tenant; later pages said personal and shared (2026-11 findability test).
RSpec.describe "preset page titles" do
  def preset_code_names
    { "presets-solo" => "personal", "presets-single-tenant" => "shared",
      "presets-open-saas" => "personal + join links", "presets-none" => "none" }
  end
  def accepted_onboarding_values = Rails.root.join("config/initializers/tenancy.rb").read[/valid_onboarding = \[(.*?)\]/, 1].scan(/:(\w+)/).flatten

  def preset_card_title(page) = guide_page_source("developer/#{page}")[/\A---\n.*?^title: (.*?)$/m, 1]

  it "maps a page to every WORKSPACE_ON_SIGNUP value the app accepts" do
    expect(preset_code_names.values.map { |name| name[/\A\w+/] }.uniq).to match_array(accepted_onboarding_values)
  end

  it "carries the code name in each preset's card title and heading" do
    preset_code_names.each do |page, name|
      expect(preset_card_title(page)).to end_with("(#{name})")
      expect(guide_page_source("developer/#{page}")).to match(/^# .*\(`:?#{Regexp.escape(name.sub(' + join links', ''))}`/)
    end
  end

  it "names the code names on the presets overview card" do
    description = guide_page_source("developer/presets")[/^description: (.*)$/, 1]

    preset_code_names.each_value { |name| expect(description).to include("(#{name})") }
  end
end
