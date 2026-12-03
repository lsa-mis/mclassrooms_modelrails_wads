require "rails_helper"

RSpec.describe "Onboarding dispatcher", type: :request do
  def admit(user, workspace)
    workspace.memberships.create!(user: user, role: Role.system_default!("owner"))
  end

  it "routes a user with no workspace to the account step" do
    configure_onboarding
    user = create(:user, :with_zero_workspaces)
    sign_in(user)

    get onboarding_path

    expect(response).to redirect_to(new_onboarding_workspace_path)
  end

  it "routes a user with a workspace but no project to the project step" do
    configure_onboarding
    user = create(:user, :with_zero_workspaces)
    workspace = create(:workspace)
    admit(user, workspace)
    sign_in(user)

    get onboarding_path

    expect(response).to redirect_to(new_onboarding_project_path)
  end

  it "routes a user with a workspace and a project to the team step" do
    configure_onboarding
    user = create(:user, :with_zero_workspaces)
    workspace = create(:workspace)
    admit(user, workspace)
    create(:project, workspace: workspace)
    sign_in(user)

    get onboarding_path

    expect(response).to redirect_to(new_onboarding_team_path)
  end

  it "PATCH marks onboarding complete and lands on the workspace" do
    configure_onboarding
    user = create(:user, :with_zero_workspaces)
    workspace = create(:workspace)
    admit(user, workspace)
    sign_in(user)

    patch onboarding_path

    expect(user.reload.onboarded?).to be(true)
    expect(response).to redirect_to(workspace_path(workspace))
    expect(flash[:notice]).to eq(I18n.t("onboardings.update.complete"))
  end
end
