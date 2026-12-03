require "rails_helper"

# D4: an invitee has not consented to anything yet, so the invitation itself
# must not disclose the workspace's name. The name appears once the recipient
# opens the accept/decline page — a deliberate, single exposure point.
RSpec.describe "neutral invitation copy", type: :mailer do
  def secret_workspace
    create(:workspace, name: "Distinctive Secret Cabal")
  end

  def workspace_invitation(workspace)
    create(:invitation, invitable: workspace, email: "invitee@example.test",
                        invited_by: create(:user))
  end

  def client_invitation(project)
    create(:invitation, :client, invitable: project, email: "client@example.test",
                                 invited_by: create(:user))
  end

  def secret_project(workspace = secret_workspace)
    create(:project, workspace: workspace, name: "Codename Bluebird")
  end

  describe "InvitationMailer#invite" do
    it "never names the workspace, in subject or body" do
      workspace = secret_workspace
      invitation = workspace_invitation(workspace)

      mail = InvitationMailer.with(invitation: invitation).invite

      expect(mail.subject).not_to include(workspace.name)
      expect(mail.body.encoded).not_to include(workspace.name)
    end

    it "identifies the inviter by their address and names the app instead" do
      invitation = workspace_invitation(secret_workspace)

      mail = InvitationMailer.with(invitation: invitation).invite

      expect(mail.subject).to include(I18n.t("application.name"))
      expect(mail.body.encoded).to include(invitation.invited_by.email_address)
    end
  end

  # D4 names invite AND invite_client. The client variant matters at least as
  # much: it goes to an external party who may have no relationship with the
  # organisation at all, and it was disclosing the project's name.
  describe "InvitationMailer#invite_client" do
    it "never names the project, in subject or body" do
      project = secret_project
      invitation = client_invitation(project)

      mail = InvitationMailer.with(invitation: invitation).invite_client

      expect(mail.subject).not_to include(project.name)
      expect(mail.body.encoded).not_to include(project.name)
    end

    it "never names the workspace either" do
      workspace = secret_workspace
      invitation = client_invitation(secret_project(workspace))

      mail = InvitationMailer.with(invitation: invitation).invite_client

      expect(mail.body.encoded).not_to include(workspace.name)
    end

    it "identifies the inviter by their address and names the app instead" do
      invitation = client_invitation(secret_project)

      mail = InvitationMailer.with(invitation: invitation).invite_client

      expect(mail.subject).to include(I18n.t("application.name"))
      expect(mail.body.encoded).to include(invitation.invited_by.email_address)
    end
  end

  describe "WorkspaceInvitationExpiringSoonNotifier" do
    it "never names the workspace in the in-app message" do
      workspace = secret_workspace
      invitation = workspace_invitation(workspace)
      inviter = invitation.invited_by

      WorkspaceInvitationExpiringSoonNotifier.with(record: invitation).deliver(inviter)

      notification = inviter.notifications.order(:created_at).last
      expect(notification.message).not_to include(workspace.name)
    end
  end

  describe "the dead received-notifier" do
    it "no longer exists" do
      expect(defined?(WorkspaceInvitationReceivedNotifier)).to be_nil
    end

    it "leaves no locale keys behind" do
      expect(I18n.exists?("notifications.workspace_invitation_received")).to be(false)
    end
  end
end
