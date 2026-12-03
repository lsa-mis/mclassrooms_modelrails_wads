# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Operations access requests", type: :system do
  it "admits a request from the list, which then reads Admitted, AAA in both themes" do
    configure_invite_only_signup
    sign_in_via_form(create(:user, :operator))
    create(:access_request, email_address: "hopeful@example.com", note: "I run the book club.")

    visit operations_workspaces_path
    click_link I18n.t("operations.nav.access_requests")
    row = find("tbody tr", text: "hopeful@example.com")
    expect(row).to have_text(I18n.t("operations.access_requests.index.status.pending"))
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")

    within(row) { click_button I18n.t("operations.access_requests.index.admit") }

    expect(page).to have_text(I18n.t("operations.access_requests.admissions.create.success"))
    row = find("tbody tr", text: "hopeful@example.com")
    expect(row).to have_text(I18n.t("operations.access_requests.index.status.admitted"))
    expect(row).to have_no_button(I18n.t("operations.access_requests.index.admit"))
    expect(axe_clean_in_both_themes?).to be(true), axe_violations_in_both_themes.join("\n")
  end
end
