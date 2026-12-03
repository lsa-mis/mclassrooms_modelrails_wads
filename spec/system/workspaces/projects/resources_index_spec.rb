# frozen_string_literal: true

require "rails_helper"

# The pointer resting on a row is a state a visitor reaches. A static
# list_group_item highlights on hover unless told not to, and the title link's
# text-interactive over that highlight is below AAA — so the row is audited
# hovered, not only at rest.
RSpec.describe "Resources index", type: :system do
  it "passes axe AAA in both themes with the pointer resting on a resource row" do
    user = create(:user)
    workspace = user.workspaces.sole
    project = create(:project, workspace: workspace, created_by: user)
    create(:resource, project: project, title: "Kickoff notes")
    sign_in_via_form(user)

    visit workspace_project_resources_path(workspace, project)
    expect(page).to have_link("Kickoff notes")

    page.find("li", text: "Kickoff notes").hover
    expect(axe_clean_in_both_themes?(axe_options)).to be(true),
      "Accessibility violations:\n#{axe_violations_in_both_themes(axe_options).join("\n")}"
  end
end
