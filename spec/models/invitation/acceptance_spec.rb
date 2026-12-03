require "rails_helper"

# Invitation::Acceptance's examples. A concern trait is not instantiated, so its
# examples describe the model; this file is scoped by directory to the trait.
RSpec.describe Invitation, type: :model do
  def owned_project
    workspace = create(:workspace)
    owner = create(:user)
    create(:membership, :owner, user: owner, workspace: workspace)
    create(:project, workspace: workspace, created_by: owner)
  end

  def invite_to_project(project, inviter:, email:, project_role: "editor")
    viewer_role = Role.system_default!("viewer")
    project.invitations.create!(
      email: email,
      role: viewer_role,
      project_role: project_role,
      invited_by: inviter,
      expires_at: 7.days.from_now
    )
  end

  describe "#accept! raise behavior" do
    it "raises Invitation::NotAcceptable when invitation is already accepted" do
      invitation = create(:invitation, :accepted)
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.to raise_error(Invitation::NotAcceptable, /no longer acceptable/i)
    end

    it "raises Invitation::NotAcceptable when invitation is expired" do
      invitation = create(:invitation, :expired)
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.to raise_error(Invitation::NotAcceptable, /no longer acceptable/i)
    end

    it "raises Invitation::NotAcceptable when invitation is declined" do
      invitation = create(:invitation, :declined)
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.to raise_error(Invitation::NotAcceptable, /no longer acceptable/i)
    end

    it "does NOT raise NotAcceptable on a valid pending invitation" do
      invitation = create(:invitation)
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.not_to raise_error
    end

    # G (SEC-1 follow-up): the granter and granted role ride as metadata; the
    # actor stays the invitee, who performed the accept.
    it "audits the granted membership with role and granter" do
      invitation = create(:invitation)
      user = create(:user)

      invitation.accept!(user)

      membership = invitation.invitable.memberships.find_by(user: user)
      entry = ActivityLog.where(action: "membership.created", trackable: membership).last
      expect(entry).to be_present
      expect(entry.metadata["role"]).to eq(invitation.role.slug)
      expect(entry.metadata["granted_by"]).to eq(invitation.invited_by_id)
    end

    it "raises Invitation::NotAcceptable when the target workspace is suspended (workspace invitation)" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)
      workspace.suspend!
      # Created outside the expect block: onboarding adds a membership of its own.
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.to raise_error(Invitation::NotAcceptable, /no longer acceptable/i)
        .and change(Membership, :count).by(0)
    end

    it "raises Invitation::NotAcceptable when the target workspace is suspended (project invitation)" do
      project = owned_project
      invitation = invite_to_project(project, inviter: project.created_by, email: "project-invitee@example.com")
      project.workspace.suspend!
      # Created outside the expect block: onboarding adds a membership of its own.
      user = create(:user)

      expect {
        invitation.accept!(user)
      }.to raise_error(Invitation::NotAcceptable, /no longer acceptable/i)
        .and change(Membership, :count).by(0)
    end
  end

  describe "#accept!" do
    it "creates a membership" do
      invitation = create(:invitation, invitable: create(:workspace))
      user = create(:user)

      expect { invitation.accept!(user) }.to change(Membership, :count).by(1)
    end

    it "prevents double-accept" do
      invitation = create(:invitation, invitable: create(:workspace))
      invitation.accept!(create(:user))
      second_user = create(:user)

      expect { invitation.accept!(second_user) }.to raise_error(Invitation::NotAcceptable)
    end

    it "sets accepted status" do
      invitation = create(:invitation, invitable: create(:workspace))
      user = create(:user)

      invitation.accept!(user)

      expect(invitation.reload.status).to eq("accepted")
      expect(invitation.accepted_by).to eq(user)
      expect(invitation.accepted_at).to be_present
    end

    it "assigns the invitation's role to the membership" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)
      user = create(:user)

      invitation.accept!(user)

      membership = workspace.memberships.find_by(user: user)
      expect(membership.role).to eq(invitation.role)
    end

    it "marks the invitee onboarded" do
      invitation = create(:invitation, invitable: create(:workspace))
      user = create(:user)

      expect { invitation.accept!(user) }.to change { user.reload.onboarded? }.from(false).to(true)
    end

    it "raises if user is already a member" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)
      user = create(:user)
      create(:membership, user: user, workspace: workspace)

      expect { invitation.accept!(user) }.to raise_error(Workspace::AlreadyMember)
    end
  end

  describe "#accept! reactivates discarded workspace membership" do
    it "reactivates discarded membership on workspace re-invite" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)
      user = create(:user)
      old_membership = create(:membership, user: user, workspace: workspace)
      create(:membership, :owner, user: create(:user), workspace: workspace)
      old_membership.deactivate!

      invitation.accept!(user)

      expect(old_membership.reload).not_to be_discarded
    end
  end

  # Regression: accept! locks the workspace before counting, so capacity holds on this
  # path too. See /docs/developer/architecture (Concurrency).
  describe "#accept! capacity enforcement (regression)" do
    it "rejects acceptance when workspace is at max_members" do
      workspace = create(:workspace, max_members: 2)
      create(:membership, :owner, workspace: workspace)
      create(:membership, workspace: workspace)
      invitation = create(:invitation, invitable: workspace)
      user = create(:user)

      expect { invitation.accept!(user) }
        .to raise_error(Workspace::AtCapacity)

      expect(workspace.memberships.kept.count).to eq(2)
      expect(invitation.reload).to be_pending
    end

    it "rejects project-invitation acceptance when workspace is at capacity" do
      workspace = create(:workspace, max_members: 2)
      owner_membership = create(:membership, :owner, workspace: workspace)
      create(:membership, workspace: workspace)
      # The owner creates the project, so the factory's membership backfill
      # cannot push the workspace over cap (spec/factories/projects.rb).
      project = create(:project, workspace: workspace, created_by: owner_membership.user)
      invitation = create(:invitation, invitable: project, project_role: "editor")
      user = create(:user)

      expect { invitation.accept!(user) }
        .to raise_error(Workspace::AtCapacity)

      expect(workspace.memberships.kept.count).to eq(2)
      expect(invitation.reload).to be_pending
    end
  end

  describe "#accept! for project invitation" do
    def project_invitee(email = "project-invitee@example.com")
      create(:user, email_address: email)
    end

    it "marks the invitee onboarded" do
      project = owned_project
      invitation = invite_to_project(project, inviter: project.created_by, email: "project-invitee@example.com")
      invitee = project_invitee

      expect { invitation.accept!(invitee) }.to change { invitee.reload.onboarded? }.from(false).to(true)
    end

    it "creates workspace membership and project membership" do
      project = owned_project
      invitation = invite_to_project(project, inviter: project.created_by, email: "project-invitee@example.com")
      invitee = project_invitee

      invitation.accept!(invitee)

      expect(project.workspace.memberships.kept.exists?(user: invitee)).to be true
      expect(project.project_memberships.exists?(user: invitee)).to be true
    end

    # Regression: granted_by is not persisted, so the audit row is the only place a
    # dropped granter on this path can show.
    it "audits the granted workspace membership with role and granter" do
      project = owned_project
      owner = project.created_by
      invitation = invite_to_project(project, inviter: owner, email: "project-invitee@example.com")
      invitee = project_invitee

      invitation.accept!(invitee)

      membership = project.workspace.memberships.find_by!(user: invitee)
      entry = ActivityLog.where(action: "membership.created", trackable: membership).last
      expect(entry).to be_present
      expect(entry.metadata["role"]).to eq(invitation.role.slug)
      expect(entry.metadata["granted_by"]).to eq(owner.id)
    end

    it "assigns the correct project role" do
      project = owned_project
      invitee = project_invitee("project-invitee2@example.com")
      invitation = invite_to_project(project, inviter: project.created_by, email: "project-invitee2@example.com",
                                              project_role: "viewer")

      invitation.accept!(invitee)

      expect(project.project_memberships.find_by(user: invitee)).to be_viewer
    end

    it "raises NotAcceptable for a discarded project" do
      project = owned_project
      project.discard!
      invitee = create(:user)
      invitation = invite_to_project(project, inviter: project.created_by, email: "project-invitee@example.com")

      expect { invitation.accept!(invitee) }.to raise_error(Invitation::NotAcceptable)
    end
  end

  describe "#accept! when user is already a project member" do
    it "raises when user is already a project member" do
      project = owned_project
      existing_user = create(:user, email_address: "already-member@example.com")
      create(:membership, user: existing_user, workspace: project.workspace)
      create(:project_membership, project: project, user: existing_user)
      invitation = invite_to_project(project, inviter: project.created_by, email: "already-member@example.com")

      expect { invitation.accept!(existing_user) }.to raise_error(ActiveRecord::RecordInvalid) { |e|
        expect(e.record.errors.details[:base]).to include(error: :already_project_member)
      }
    end
  end

  describe "#accept! reactivates discarded workspace membership for project invitation" do
    it "reactivates the discarded membership" do
      project = owned_project
      workspace = project.workspace
      user = create(:user)
      workspace_membership = create(:membership, user: user, workspace: workspace)
      create(:membership, :owner, workspace: workspace)
      workspace_membership.deactivate!
      invitation = invite_to_project(project, inviter: project.created_by, email: user.email_address)

      invitation.accept!(user)

      expect(workspace_membership.reload).not_to be_discarded
      expect(project.project_memberships.exists?(user: user)).to be true
    end
  end

  # Shared consumption core used by both the session-based (Signupable) and
  # column-based (Authentication#claim_pending_invitation!) acceptance paths.
  describe ".consume!" do
    it "accepts the matching invitation and returns it" do
      workspace = create(:workspace)
      invitation = create(:invitation, invitable: workspace)
      user = create(:user)

      result = Invitation.consume!(token: invitation.token, user: user)

      expect(result).to eq(invitation)
      expect(invitation.reload).to be_accepted
      expect(workspace.memberships.kept.exists?(user: user)).to be true
    end

    it "returns nil when the token is nil" do
      user = create(:user)

      expect(Invitation.consume!(token: nil, user: user)).to be_nil
    end

    it "returns nil when the token is empty" do
      user = create(:user)

      expect(Invitation.consume!(token: "", user: user)).to be_nil
    end

    it "returns nil when no invitation matches the token" do
      user = create(:user)

      expect(Invitation.consume!(token: "does-not-exist", user: user)).to be_nil
    end

    it "raises Invitation::NotAcceptable when the invitation is no longer acceptable" do
      invitation = create(:invitation, :accepted, invitable: create(:workspace))
      user = create(:user)

      expect {
        Invitation.consume!(token: invitation.token, user: user)
      }.to raise_error(Invitation::NotAcceptable)
    end

    context "with expected_email (email-match guard)" do
      it "accepts when the proven email matches the invitation email (case-insensitive)" do
        invitation = create(:invitation, invitable: create(:workspace), email: "Invitee@Example.com")
        matching = create(:user, email_address: "invitee@example.com")

        result = Invitation.consume!(token: invitation.token, user: matching, expected_email: matching.email_address)

        expect(result).to eq(invitation)
        expect(invitation.reload).to be_accepted
      end

      it "raises EmailMismatch when the proven email differs from the invitation email" do
        workspace = create(:workspace)
        invitation = create(:invitation, invitable: workspace, email: "invitee@example.com")
        other = create(:user, email_address: "someone-else@example.com")

        expect {
          Invitation.consume!(token: invitation.token, user: other, expected_email: other.email_address)
        }.to raise_error(Invitation::EmailMismatch)

        expect(invitation.reload).to be_pending
        expect(workspace.memberships.kept.exists?(user: other)).to be false
      end

      it "is a kind of NotAcceptable so existing boundary rescues still catch it" do
        expect(Invitation::EmailMismatch.ancestors).to include(Invitation::NotAcceptable)
      end

      it "consumes a magic-link invitation (nil email) regardless of expected_email" do
        invitation = create(:invitation, :magic_link, invitable: create(:workspace))
        anyone = create(:user, email_address: "anyone@example.com")

        result = Invitation.consume!(token: invitation.token, user: anyone, expected_email: anyone.email_address)

        expect(result).to eq(invitation)
        expect(invitation.reload).to be_accepted
      end

      it "skips the guard when expected_email is not provided (direct callers)" do
        invitation = create(:invitation, invitable: create(:workspace), email: "invitee@example.com")
        # The user's email differs, but no expected_email is passed.
        user = create(:user)

        result = Invitation.consume!(token: invitation.token, user: user)

        expect(result).to eq(invitation)
      end
    end
  end

  describe "client invitations" do
    def clientside_project
      Role.system_default!("owner")
      create(:project, clientside_enabled: true)
    end

    def invite_client(project, email: "dana@bigco.com")
      Invitation.invite_client!(project: project, email: email, invited_by: create(:user))
    end

    def client_user(email = "dana@bigco.com")
      create(:user, :with_zero_workspaces, email_address: email)
    end

    it "is a client invite when it is flagged as one" do
      invitation = build(:invitation, :client, invitable: clientside_project)

      expect(invitation.client_invite?).to be(true)
      expect(invitation).to be_valid
    end

    it "is not a client invite unless it is flagged as one" do
      expect(build(:invitation).client_invite?).to be(false)
    end

    it "allows a nil role only for client invites" do
      Role.system_default!("owner")
      member = build(:invitation, role: nil)

      expect(member).not_to be_valid

      expect(member.errors[:role]).to be_present
    end

    it ".invite_client! creates the invite and enqueues the client mailer" do
      project = clientside_project
      inviter = create(:user)

      expect {
        Invitation.invite_client!(project: project, email: "dana@bigco.com",
                                  invited_by: inviter)
      }.to have_enqueued_mail(InvitationMailer, :invite_client)

      invitation = Invitation.last
      expect(invitation.client).to be(true)
      expect(invitation.role).to be_nil
      expect(invitation.invitable).to eq(project)
    end

    it "accept! creates a ClientAccess and stamps onboarded_at" do
      project = clientside_project
      invitation = invite_client(project)
      client = client_user

      expect { invitation.accept!(client) }.to change { project.client_accesses.kept.count }.by(1)

      expect(project.client?(client)).to be(true)
      expect(client.reload.onboarded?).to be(true)
      expect(invitation.reload).to be_accepted
    end

    it "consume! still guards against a mismatched email (bearer protection)" do
      invitation = invite_client(clientside_project)
      other = client_user("evil@example.com")

      expect { Invitation.consume!(token: invitation.token, user: other, expected_email: other.email_address) }
        .to raise_error(Invitation::EmailMismatch)
    end

    it "accept! raises NotAcceptable when Clientside is disabled (undiscard bypass)" do
      project = clientside_project
      invitation = invite_client(project)
      client = client_user
      project.client_accesses.create!(user: client).discard!
      project.update!(clientside_enabled: false)

      expect { invitation.accept!(client) }.to raise_error(Invitation::NotAcceptable, /clientside is disabled/i)
    end

    it "accept! still succeeds when Clientside is enabled (happy path)" do
      project = clientside_project
      invitation = invite_client(project, email: "happy@bigco.com")
      client = client_user("happy@bigco.com")

      expect { invitation.accept!(client) }.to change { project.client_accesses.kept.count }.by(1)

      expect(invitation.reload).to be_accepted
    end

    it "is invalid when invitable is a Workspace, not a Project" do
      Role.system_default!("owner")
      invitation = build(:invitation, :client, invitable: create(:workspace))

      expect(invitation).not_to be_valid

      expect(invitation.errors[:base]).to be_present
    end

    it "accept! for a client invitation to a discarded project raises NotAcceptable and creates no ClientAccess" do
      project = clientside_project
      invitation = invite_client(project)
      client = client_user
      project.discard!

      expect { invitation.accept!(client) }.to raise_error(Invitation::NotAcceptable)

      expect(ClientAccess.where(user: client, project: project)).to be_empty
    end

    # accept!'s admittable? guard reads the workspace through the project: archived keeps
    # existing client access but refuses a new admission.
    it "accept! for a client invitation whose workspace is archived raises NotAcceptable and creates no ClientAccess" do
      project = clientside_project
      invitation = invite_client(project, email: "arch@bigco.com")
      client = client_user("arch@bigco.com")
      project.workspace.archive!

      expect { invitation.accept!(client) }.to raise_error(Invitation::NotAcceptable)

      expect(ClientAccess.where(user: client, project: project)).to be_empty
    end
  end

  # Under :shared posture signup pre-creates a Member membership, which accept!
  # adopts rather than treating as a duplicate accept.
  describe "#accept! reconciles role under :shared posture" do
    def configure_shared_onboarding(slug: "acme")
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(slug)
    end

    def shared_posture_cast
      shared_workspace = create(:workspace, slug: "acme", personal: false)
      admin_role = Role.system_default!("admin")
      member_role = Role.system_default!("member")
      [ shared_workspace, admin_role, member_role ]
    end

    def shared_invitation(workspace, role:, email:)
      create(:invitation, invitable: workspace, role: role, email: email, invited_by: create(:user))
    end

    it "promotes the placeholder Member to the invitation's Admin role" do
      configure_shared_onboarding
      shared_workspace, admin_role, member_role = shared_posture_cast
      invitee = create(:user, email_address: "newbie@example.com")
      # Callback created a Member membership; verify state before reconciliation.
      placeholder = shared_workspace.memberships.find_by!(user: invitee)
      expect(placeholder.role).to eq(member_role)
      invitation = shared_invitation(shared_workspace, role: admin_role, email: "newbie@example.com")

      expect {
        invitation.accept!(invitee)
      }.not_to raise_error

      expect(shared_workspace.memberships.where(user: invitee).count).to eq(1)
      expect(placeholder.reload.role).to eq(admin_role)
    end

    it "no-ops when the invitation's role matches the placeholder Member role" do
      configure_shared_onboarding
      shared_workspace, _admin_role, member_role = shared_posture_cast
      invitee = create(:user, email_address: "samerole@example.com")
      invitation = shared_invitation(shared_workspace, role: member_role, email: "samerole@example.com")

      expect { invitation.accept!(invitee) }.not_to raise_error

      expect(shared_workspace.memberships.where(user: invitee).count).to eq(1)
    end
  end
end
