# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Clientside resources", type: :request do
  it "shows a client-visible resource" do
    project = sign_in_client_with_project
    resource = create(:resource, project: project, status: "published", shared_with_client: true)

    get clientside_project_resource_path(project, resource)

    expect(response).to have_http_status(:ok)
    expect(response.body).to include(resource.title)
  end

  it "refuses a draft resource" do
    project = sign_in_client_with_project
    draft = create(:resource, project: project, status: "draft", shared_with_client: true)

    get clientside_project_resource_path(project, draft)

    expect(response).to redirect_to(clientside_project_path(project))
    # Same message as unshared, on purpose: a client is not told why (#526).
    expect(flash[:alert]).to eq(I18n.t("clientside.area.resource_unavailable"))
  end

  it "refuses an unshared resource" do
    project = sign_in_client_with_project
    unshared = create(:resource, project: project, status: "published", shared_with_client: false)

    get clientside_project_resource_path(project, unshared)

    expect(response).to redirect_to(clientside_project_path(project))
    expect(flash[:alert]).to eq(I18n.t("clientside.area.resource_unavailable"))
  end

  it "refuses a deleted resource" do
    project = sign_in_client_with_project
    deleted = create(:resource, project: project, status: "published", shared_with_client: true)
    deleted.discard!

    get clientside_project_resource_path(project, deleted)

    expect(response).to redirect_to(clientside_project_path(project))
    expect(flash[:alert]).to eq(I18n.t("clientside.area.resource_unavailable"))
  end

  it "refuses access for a non-client" do
    sign_in_client_with_project
    # A distinct name: a same-slug draw would resolve the client's own project and skip the redirect.
    other = create(:project, clientside_enabled: true, name: "Unrelated Non-Client Project")
    resource = create(:resource, project: other, status: "published", shared_with_client: true)

    get clientside_project_resource_path(other, resource)

    expect(response).to redirect_to(clientside_projects_path)
  end
end
