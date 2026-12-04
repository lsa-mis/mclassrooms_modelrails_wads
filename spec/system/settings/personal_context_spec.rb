require "rails_helper"

RSpec.describe "Settings hub — identity context", type: :system do
  def sidebar_selector
    "aside[aria-label='#{I18n.t("settings.sidebar.aria_label")}']"
  end

  it "renders the identity-context sidebar with all user-tier items" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path

    within(sidebar_selector) do
      expect(page).to have_link(I18n.t("settings.sidebar.items.profile"))
      expect(page).to have_link(I18n.t("settings.sidebar.items.notifications"))
      expect(page).to have_link(I18n.t("settings.sidebar.items.security"))
      expect(page).to have_link(I18n.t("settings.sidebar.items.appearance"))

      expect(page).not_to have_link(I18n.t("settings.sidebar.items.members"))
      expect(page).not_to have_link(I18n.t("settings.sidebar.items.invitations"))
      expect(page).not_to have_link(I18n.t("settings.sidebar.items.limits_and_plan"))
    end
  end

  it "marks the current page in the sidebar with aria-current" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path
    within(sidebar_selector) do
      expect(page).to have_css(
        "a[aria-current='page']",
        text: I18n.t("settings.sidebar.items.profile")
      )
    end
  end

  it "passes axe-core at WCAG 2.2 AAA in light and dark modes" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path

    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations found:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
