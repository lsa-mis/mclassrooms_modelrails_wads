require "rails_helper"

RSpec.describe "Clientside projects", type: :request do
  it "lists the projects the user is a client of" do
    project = sign_in_client_with_project

    get clientside_projects_path

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(project.name)
  end

  it "shows a project's client area with only client-visible resources" do
    project = sign_in_client_with_project
    visible = create(:resource, project: project, status: "published", shared_with_client: true)
    hidden = create(:resource, project: project, status: "published", shared_with_client: false)

    get clientside_project_path(project)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(visible.title)
    expect(response.body).not_to include(hidden.title)
  end

  it "redirects a non-client away from a project they have no access to" do
    sign_in_client_with_project
    other = create(:project, clientside_enabled: true)
    # The record id keeps this slug from colliding with the client's own project (#456).
    other.update_column(:slug, "no-access-#{other.id}")

    get clientside_project_path(other)

    expect(response).to redirect_to(clientside_projects_path)
  end

  it "blocks the area when Clientside is turned off" do
    project = sign_in_client_with_project
    project.update!(clientside_enabled: false)

    get clientside_project_path(project)

    expect(response).to redirect_to(clientside_projects_path)
    # Several guards share this redirect; only the alert says which refused (#526).
    expect(flash[:alert]).to eq(I18n.t("clientside.area.unavailable"))
  end
end
