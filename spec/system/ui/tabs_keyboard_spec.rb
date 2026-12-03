# frozen_string_literal: true

require "rails_helper"

# APG tabs: which arrow keys navigate follows `aria-orientation`, and `activation:`
# decides whether moving focus also reveals the panel. Base shipped automatic +
# horizontal only; both remain the defaults, so existing call sites are unaffected.
RSpec.describe "Tabs keyboard model", type: :system do
  def selected = page.find("[role=tab][aria-selected=true]").text

  def open_tabs_on_profile(scenario)
    visit "/rails/view_components/ui/tabs_component/#{scenario}"
    find("[role=tab]", text: "Profile").click
  end

  describe "horizontal + automatic (the defaults)" do
    it "moves and activates with ArrowRight" do
      open_tabs_on_profile("basic")

      cdp_press(:Right)

      expect(selected).to eq("Password")
    end

    # The control that proves the vertical case below is not vacuous.
    it "ignores ArrowDown" do
      open_tabs_on_profile("basic")

      cdp_press(:Down)

      expect(selected).to eq("Profile")
    end
  end

  describe "vertical" do
    it "moves and activates with ArrowDown" do
      open_tabs_on_profile("vertical")

      cdp_press(:Down)

      expect(selected).to eq("Password")
    end

    it "ignores ArrowRight" do
      open_tabs_on_profile("vertical")

      cdp_press(:Right)

      expect(selected).to eq("Profile")
    end
  end

  describe "manual activation" do
    it "moves focus without revealing the panel" do
      open_tabs_on_profile("manual")

      cdp_press(:Right)

      expect(focused_text).to eq("Password")
      expect(selected).to eq("Profile")
    end

    it "reveals the focused panel on Enter" do
      open_tabs_on_profile("manual")

      cdp_press(:Right)
      cdp_press(:Enter)

      expect(selected).to eq("Password")
    end
  end
end
