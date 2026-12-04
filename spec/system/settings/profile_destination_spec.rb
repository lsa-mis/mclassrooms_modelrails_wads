require "rails_helper"

RSpec.describe "Account Profile destination", type: :system do
  it "renders the disambiguated personal Profile H1" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path
    expect(page).to have_selector(:element, "h1", text: I18n.t("settings.pages.profile_personal.h1"))
  end

  it "renders the personal-Profile description" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path
    expect(page).to have_text(I18n.t("settings.pages.profile_personal.description"))
  end

  it "passes axe-core at WCAG 2.2 AAA in light and dark modes" do
    sign_in_via_form(create(:user))

    visit edit_settings_profile_path
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
