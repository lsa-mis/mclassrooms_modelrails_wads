require "rails_helper"

RSpec.describe "Workspace settings danger zone", type: :system do
  def acme
    create(:workspace, name: "Acme Inc")
  end

  def sign_in_member(workspace, *traits)
    user = create(:user)
    create(:membership, *traits, user: user, workspace: workspace)
    sign_in_via_form(user)
  end

  def aaa_only
    { runOnly: { type: "tag", values: [ "wcag2aaa" ] } }
  end

  context "as an owner" do
    it "archives (not deletes) via the Archive action" do
      workspace = acme
      sign_in_member(workspace, :owner)

      visit edit_workspace_settings_path(workspace)
      click_button I18n.t("workspaces.archive.trigger")
      expect(page).to have_css("dialog[open]")
      expect(page).to have_text(I18n.t("workspaces.archive.confirm"))
      within("dialog[open]") { click_button I18n.t("workspaces.archive.confirm_action") }

      expect(page).to have_current_path(workspaces_path)
      expect(page).to have_text(I18n.t("workspaces.archivals.create.success"))
      expect(workspace.reload).to be_archived
      expect(workspace.reload).not_to be_discarded
    end

    it "requires typing the workspace name before Delete enables" do
      workspace = acme
      sign_in_member(workspace, :owner)

      visit edit_workspace_settings_path(workspace)
      click_button I18n.t("workspaces.destroy.trigger")
      within("dialog[open]") do
        expect(page).to have_button(I18n.t("workspaces.destroy.confirm_action"), disabled: true)
        fill_in I18n.t("modals.confirm_input_label", name: workspace.name), with: "wrong name"
        expect(page).to have_button(I18n.t("workspaces.destroy.confirm_action"), disabled: true)
        fill_in I18n.t("modals.confirm_input_label", name: workspace.name), with: "  Acme Inc  "
        expect(page).to have_button(I18n.t("workspaces.destroy.confirm_action"), disabled: false)
        click_button I18n.t("workspaces.destroy.confirm_action")
      end

      expect(page).to have_current_path(workspaces_path)
      expect(workspace.reload).to be_discarded
    end

    it "passes axe AAA with the archive dialog open, both themes" do
      workspace = acme
      sign_in_member(workspace, :owner)

      visit edit_workspace_settings_path(workspace)
      click_button I18n.t("workspaces.archive.trigger")

      expect(page).to have_css("dialog[open]")
      expect(axe_clean_in_both_themes?(aaa_only)).to be(true),
        "Accessibility violations:\n#{axe_violations_in_both_themes(aaa_only).join("\n")}"
    end

    it "passes axe AAA with the delete dialog open, both themes" do
      workspace = acme
      sign_in_member(workspace, :owner)

      visit edit_workspace_settings_path(workspace)
      click_button I18n.t("workspaces.destroy.trigger")

      expect(page).to have_css("dialog[open]")
      expect(axe_clean_in_both_themes?(aaa_only)).to be(true),
        "Accessibility violations:\n#{axe_violations_in_both_themes(aaa_only).join("\n")}"
    end
  end

  context "on a personal (home) workspace" do
    it "shows no Archive or Delete controls (home workspaces are lifecycle-exempt)" do
      home = create(:workspace, personal: true)
      sign_in_member(home, :owner)

      visit edit_workspace_settings_path(home)

      expect(page).to have_selector(:element, "h1", text: CGI.unescapeHTML(I18n.t("settings.pages.workspace_limits_and_plan.h1_html")))
      expect(page).to have_no_button(I18n.t("workspaces.archive.trigger"))
      expect(page).to have_no_button(I18n.t("workspaces.destroy.trigger"))
    end
  end

  context "as a plain member (no manage_settings permission)" do
    it "cannot reach the Settings page at all" do
      workspace = acme
      create(:membership, :owner, workspace: workspace)
      sign_in_member(workspace)

      visit edit_workspace_settings_path(workspace)

      expect(page).to have_current_path(workspace_path(workspace))
      expect(page).to have_text(I18n.t("errors.not_authorized"))
    end
  end
end
