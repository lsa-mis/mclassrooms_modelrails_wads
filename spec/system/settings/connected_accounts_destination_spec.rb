require "rails_helper"

RSpec.describe "Account Security destination", type: :system do
  it "renders the Security H1 (sidebar label parity)" do
    sign_in_via_form(create(:user))

    visit settings_connected_accounts_path
    expect(page).to have_selector(:element, "h1", text: I18n.t("settings.pages.security.h1"))
  end

  it "renders the Security description" do
    sign_in_via_form(create(:user))

    visit settings_connected_accounts_path
    expect(page).to have_text(I18n.t("settings.pages.security.description"))
  end

  it "passes axe-core at WCAG 2.2 AAA in light and dark modes" do
    sign_in_via_form(create(:user))

    visit settings_connected_accounts_path
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end

  it "passes axe-core at WCAG 2.2 AAA in both themes while offering a provider to connect" do
    sign_in_via_form(create(:user))

    allow(Rails.application.credentials).to receive(:dig).and_call_original
    allow(Rails.application.credentials).to receive(:dig)
      .with(:oauth, :github, :client_id).and_return("test-github-client-id")

    visit settings_connected_accounts_path

    expect(page).to have_button(I18n.t("settings.connected_accounts.index.connect_action", provider: "GitHub"))
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
