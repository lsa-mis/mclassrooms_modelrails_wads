require "rails_helper"

RSpec.describe "Accepting a client invitation", type: :request do
  it "an existing user gets a ClientAccess and lands in the client area" do
    project = create(:project, clientside_enabled: true)
    invitation = Invitation.invite_client!(project: project, email: "dana@bigco.com",
                                           invited_by: project.created_by)
    client = create(:user, :with_zero_workspaces, email_address: "dana@bigco.com")
    sign_in(client)

    post accept_invitation_path(token: invitation.token)

    expect(project.client?(client)).to be(true)
    expect(response).to redirect_to(clientside_project_path(project))
  end
end
