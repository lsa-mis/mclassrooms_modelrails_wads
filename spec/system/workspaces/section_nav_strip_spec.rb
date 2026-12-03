require "rails_helper"

RSpec.describe "Workspace shell section-nav strip (mobile)", type: :system do
  it "shows Overview/Projects/Settings as an in-page strip with the current page marked" do
    user = create(:user)
    workspace = create(:workspace, personal: false)
    create(:membership, :owner, user: user, workspace: workspace)
    sign_in_via_form(user)
    cdp_resize(375, 667)

    visit workspace_path(workspace)
    expect(page).to have_css("nav[aria-labelledby='section-nav-strip-heading'] a[aria-current='page']",
                             text: I18n.t("workspaces.sidebar.overview"))
    expect(page).to have_no_css("#mobile-menu-panel nav a", text: I18n.t("workspaces.sidebar.projects"))
  end
end
