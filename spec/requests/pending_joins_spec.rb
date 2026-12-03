require "rails_helper"

# The pre-existing user's own parked open-link join (Flow B). The token is
# stashed by an unauthenticated join POST and survives login (SEC-4's
# SESSION_KEYS_SURVIVING_LOGIN), so a password sign-in leaves it in the session
# for these actions to accept or dismiss.
RSpec.describe "PendingJoins", type: :request do
  def open_link_workspace
    permit_open_join_links
    create(:workspace, personal: false, join_policy: "open_link")
  end

  def park_join_and_sign_in(user, workspace)
    Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
    link = create(:workspace_join_link, workspace: workspace)

    post workspace_join_path(workspace, token: link.plaintext_token) # stash (unauthenticated)
    sign_in(user)                                                    # preserves the token
    link
  end

  def password_user
    create(:user, password: "SecureP@ssw0rd123!")
  end

  describe "POST /pending_join (accept)" do
    it "admits the user and announces it" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      post pending_join_path

      expect(response).to redirect_to(workspace_path(workspace))
      expect(flash[:notice]).to eq(I18n.t("pending_joins.create.joined", workspace_name: workspace.name))
      expect(user.memberships.kept.where(workspace: workspace)).to exist
      expect(session[:pending_join_token]).to be_nil
    end

    # Accepting a parked join is still a self-join: the user is the actor, so
    # member-added goes to the owner only and WorkspaceJoinedNotifier orients
    # the joiner.
    it "leaves the joiner out of member-added, notifies the owner, and orients the joiner" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      owner_role = Role.find_or_create_by!(slug: "owner", workspace_id: nil) { |r| r.name = "Owner" }
      owner = create(:user)
      workspace.memberships.create!(user: owner, role: owner_role)
      Noticed::Notification.delete_all

      post pending_join_path

      member_added = Noticed::Notification
        .where(type: "WorkspaceMemberAddedNotifier::Notification").map(&:recipient)
      expect(member_added).to contain_exactly(owner)
      expect(
        Noticed::Notification.where(recipient: user, type: "WorkspaceJoinedNotifier::Notification").count
      ).to eq 1
    end

    # A link revoked between page load and submit is refused by admit's re-check (#1061).
    it "refuses a link revoked between the resolver and the write" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      allow(WorkspaceJoinLink).to receive(:find_active).and_wrap_original do |original, *args|
        original.call(*args).tap do |found|
          WorkspaceJoinLink.find(found.id).revoke! if found
        end
      end

      post pending_join_path

      expect(user.memberships.kept.where(workspace: workspace)).not_to exist,
        "the link was revoked before the write and the user was admitted anyway — " \
        "the posture was checked when the page loaded and never re-read"
      expect(session[:pending_join_token]).to be_nil
    end

    it "reports the join as unavailable when the link was revoked in the meantime" do
      user = password_user
      workspace = open_link_workspace
      link = park_join_and_sign_in(user, workspace)

      link.revoke!

      post pending_join_path

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("pending_joins.create.unavailable"))
      expect(user.memberships.kept.where(workspace: workspace)).not_to exist
    end

    it "reports the join as unavailable when the parked link expired in the meantime (#952)" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      travel_to 8.days.from_now do
        post pending_join_path

        expect(response).to redirect_to(root_path)
        expect(flash[:alert]).to eq(I18n.t("pending_joins.create.unavailable"))
        expect(user.memberships.kept.where(workspace: workspace)).not_to exist
      end
    end

    it "reports a generic failure when the workspace is at capacity" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      workspace.update!(max_members: 1)
      create(:membership, workspace: workspace, user: create(:user))

      post pending_join_path

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("pending_joins.create.could_not_join", workspace_name: workspace.name))
      expect(user.memberships.kept.where(workspace: workspace)).not_to exist
    end
  end

  describe "DELETE /pending_join (dismiss)" do
    it "clears the parked join and announces the dismissal" do
      user = password_user
      workspace = open_link_workspace
      park_join_and_sign_in(user, workspace)

      delete pending_join_path

      expect(flash[:notice]).to eq(I18n.t("pending_joins.destroy.dismissed"))
      expect(session[:pending_join_token]).to be_nil
      expect(user.memberships.kept.where(workspace: workspace)).not_to exist
    end
  end
end
