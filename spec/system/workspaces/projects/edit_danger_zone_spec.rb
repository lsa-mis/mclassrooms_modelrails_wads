require "rails_helper"

RSpec.describe "Project edit danger zone", type: :system do
  def sign_in_as_creator_of_project
    creator = create(:user)
    project = create(:project, created_by: creator, name: "Launch Plan")
    sign_in_via_form(creator)
    project
  end

  context "as the project creator" do
    it "archives (not deletes) via the Archive action" do
      project = sign_in_as_creator_of_project

      visit edit_workspace_project_path(project.workspace, project)
      click_button I18n.t("workspaces.projects.archive.trigger")
      expect(page).to have_css("dialog[open]")
      expect(page).to have_text(I18n.t("workspaces.projects.archive.confirm"))

      within("dialog[open]") { click_button I18n.t("workspaces.projects.archive.confirm_action") }

      expect(page).to have_current_path(workspace_projects_path(project.workspace))
      expect(page).to have_text(I18n.t("workspaces.projects.archivals.create.success"))
      expect(project.reload).to be_archived
      expect(project.reload).not_to be_discarded
    end

    it "deletes permanently via the Delete action" do
      project = sign_in_as_creator_of_project

      visit edit_workspace_project_path(project.workspace, project)
      click_button I18n.t("workspaces.projects.destroy.trigger")
      expect(page).to have_css("dialog[open]")
      expect(page).to have_text(I18n.t("workspaces.projects.destroy.confirm"))

      within("dialog[open]") { click_button I18n.t("workspaces.projects.destroy.confirm_action") }

      expect(page).to have_current_path(workspace_projects_path(project.workspace))
      expect(page).to have_text(I18n.t("workspaces.projects.destroy.success"))
      expect(project.reload).to be_discarded
    end

    it "passes axe AAA with the archive dialog open, both themes" do
      project = sign_in_as_creator_of_project

      visit edit_workspace_project_path(project.workspace, project)
      click_button I18n.t("workspaces.projects.archive.trigger")
      expect(page).to have_css("dialog[open]")
      expect(axe_clean_in_both_themes?(axe_options)).to be(true),
        "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
    end
  end

  context "as a project viewer (not the creator, no manage_workspace permission)" do
    it "cannot reach the edit page at all (edit? defers to update?, creator-only)" do
      project = create(:project, created_by: create(:user), name: "Launch Plan")
      viewer = create(:user)
      create(:project_membership, :viewer, project: project, user: viewer)
      sign_in_via_form(viewer)

      visit edit_workspace_project_path(project.workspace, project)
      expect(page).to have_current_path(workspace_path(project.workspace))
      expect(page).to have_text(I18n.t("errors.not_authorized"))
    end
  end
end
