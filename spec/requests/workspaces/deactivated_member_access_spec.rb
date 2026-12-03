# frozen_string_literal: true

require "rails_helper"

# #931: a removed member who still held a workspace URL got an endless
# redirect. `User#workspaces` ran through EVERY membership, discarded ones
# included, so WorkspaceScoped resolved the workspace anyway, the policy then
# refused, and `user_not_authorized` sent the browser back to the very page
# that had just refused it.
RSpec.describe "Deactivated member workspace access", type: :request do
  def workspace_of_signed_in_removed_member
    workspace = create(:workspace)
    owner = create(:user)
    member = create(:user)
    create(:membership, :owner, user: owner, workspace: workspace)
    create(:membership, user: member, workspace: workspace).deactivate!
    sign_in(member)
    workspace
  end

  it "sends a removed member to the workspace index, not back to the workspace" do
    workspace = workspace_of_signed_in_removed_member

    get workspace_path(workspace)

    expect(response).to redirect_to(workspaces_path)
    expect(response.headers["Location"]).not_to include(workspace_path(workspace))
    expect(flash[:alert]).to eq(I18n.t("workspaces.not_found"))
  end

  it "settles on the index in a single hop" do
    workspace = workspace_of_signed_in_removed_member

    get workspace_path(workspace)
    follow_redirect!

    expect(response).to have_http_status(:ok)
  end

  # Defense in depth for the same loop: the handler must not answer with the refused workspace path.
  # Fork: it answers with find_a_room_path (ApplicationController#not_authorized_redirect_path).
  describe "the not-authorized handler" do
    it "redirects to find_a_room rather than to the refused page" do
      workspace = workspace_of_signed_in_removed_member
      visitor = create(:user)
      create(:membership, user: visitor, workspace: workspace)
      sign_in(visitor)
      # Nothing real refuses a kept member on this page any more (that was the
      # bug), so the refusal is stubbed to reach the handler branch.
      allow(WorkspacePolicy).to receive(:new)
        .and_return(instance_double(WorkspacePolicy, show?: false))

      get workspace_path(workspace)

      expect(response).to redirect_to(find_a_room_path)
      expect(response.headers["Location"]).not_to include(workspace_path(workspace))
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
    end
  end
end
