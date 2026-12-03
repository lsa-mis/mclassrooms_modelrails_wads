require "rails_helper"

RSpec.describe "Projects index archived section", type: :system do
  def sign_in_with_active_and_archived_projects
    creator = create(:user)
    workspace = create(:workspace)
    create(:membership, :owner, user: creator, workspace: workspace)
    archived_project = create(:project, workspace: workspace, created_by: creator, name: "Old Project")
    archived_project.archive!
    sign_in_via_form(creator)
    archived_project
  end

  it "moves archived projects out of the main list into the Archived section" do
    archived_project = sign_in_with_active_and_archived_projects
    workspace = archived_project.workspace
    visit workspace_projects_path(workspace)
    within("[data-test='archived-projects']") do
      expect(page).to have_text(archived_project.name)
    end
    expect(page).to have_no_link(archived_project.name, href: workspace_project_path(workspace, archived_project))
  end

  it "restores from the Archived section" do
    archived_project = sign_in_with_active_and_archived_projects
    workspace = archived_project.workspace
    visit workspace_projects_path(workspace)
    within("[data-test='archived-projects']") { click_button I18n.t("lifecycle.restore") }
    expect(page).to have_text(I18n.t("workspaces.projects.archivals.destroy.success"))
    expect(archived_project.reload).not_to be_archived
  end

  it "keeps the archived project's own page reachable, with a Restore banner" do
    archived_project = sign_in_with_active_and_archived_projects
    workspace = archived_project.workspace
    visit workspace_project_path(workspace, archived_project)
    within("[data-test='archived-banner']") do
      expect(page).to have_text(I18n.t("workspaces.projects.archived_banner"))
      click_button I18n.t("lifecycle.restore")
    end
    expect(page).to have_text(I18n.t("workspaces.projects.archivals.destroy.success"))
    expect(archived_project.reload).not_to be_archived
  end

  it "passes axe AAA in both themes with an archived project present" do
    workspace = sign_in_with_active_and_archived_projects.workspace
    visit workspace_projects_path(workspace)
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end

  # The pointer resting on a row is a state a visitor reaches. A static
  # list_group_item highlights on hover unless told not to, and the Restore
  # button's text-interactive over that highlight is below AAA — so the row is
  # audited hovered.
  it "passes axe AAA with the pointer resting on an archived row" do
    workspace = sign_in_with_active_and_archived_projects.workspace
    visit workspace_projects_path(workspace)
    within("[data-test='archived-projects']") { page.find("li", match: :first).hover }
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
