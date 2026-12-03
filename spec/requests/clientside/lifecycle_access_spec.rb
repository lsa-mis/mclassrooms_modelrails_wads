# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Clientside lifecycle access", type: :request do
  def expect_generic_no_access_on_show(project)
    get clientside_project_path(project)

    expect(response).to redirect_to(clientside_projects_path)
    expect(flash[:alert]).to eq(I18n.t("clientside.area.no_access"))
    expect(flash[:alert]).not_to match(/archived|deleted|locked|suspended/i)
  end

  def expect_absent_from_index(project)
    get clientside_projects_path

    expect(response.body).not_to include(clientside_project_path(project))
    expect(response.body).not_to match(/archived|deleted|locked|suspended/i)
  end

  context "project's workspace is suspended" do
    it "excludes it from the clientside index" do
      project = sign_in_client_with_project
      project.workspace.suspend!

      expect_absent_from_index(project)
    end

    it "redirects show to the index with the generic no-access message" do
      project = sign_in_client_with_project
      project.workspace.suspend!

      expect_generic_no_access_on_show(project)
    end
  end

  context "project is discarded" do
    it "excludes it from the index" do
      project = sign_in_client_with_project
      project.discard!

      expect_absent_from_index(project)
    end

    it "blocks show with generic no-access" do
      project = sign_in_client_with_project
      project.discard!

      expect_generic_no_access_on_show(project)
    end
  end

  context "project's workspace is discarded" do
    it "excludes it from the index" do
      project = sign_in_client_with_project
      project.workspace.discard!

      expect_absent_from_index(project)
    end

    it "blocks show with generic no-access" do
      project = sign_in_client_with_project
      project.workspace.discard!

      expect_generic_no_access_on_show(project)
    end
  end

  context "project's workspace is archived" do
    it "still appears in the index" do
      project = sign_in_client_with_project
      project.workspace.archive!

      get clientside_projects_path

      expect(response.body).to include(clientside_project_path(project))
    end

    it "still renders show" do
      project = sign_in_client_with_project
      project.workspace.archive!

      get clientside_project_path(project)

      expect(response).to have_http_status(:ok)
    end
  end
end
