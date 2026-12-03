require "rails_helper"

RSpec.describe "Docs tool enablement guard", type: :request do
  it "allows the resources index when docs is enabled" do
    _user, workspace, project = sign_in_project_creator

    get workspace_project_resources_path(workspace, project)

    expect(response).to have_http_status(:ok)
  end

  it "redirects to the project when docs is disabled" do
    _user, workspace, project = sign_in_project_creator
    project.update!(enabled_tools: [])

    get workspace_project_resources_path(workspace, project)

    expect(response).to redirect_to(workspace_project_path(workspace, project))
    expect(flash[:alert]).to eq(I18n.t("project_tools.disabled"))
  end
end
