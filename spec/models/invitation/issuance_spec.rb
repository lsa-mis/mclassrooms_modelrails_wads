require "rails_helper"

# Invitation::Issuance's examples. A concern trait is not instantiated, so its
# examples describe the model; this file is scoped by directory to the trait.
RSpec.describe Invitation, type: :model do
  describe ".bulk_invite!" do
    def workspace_with_inviter
      workspace = create(:workspace)
      inviter = create(:user)
      create(:membership, :owner, user: inviter, workspace: workspace)
      [ workspace, inviter ]
    end

    def bulk_invite(workspace, inviter, emails)
      Invitation.bulk_invite!(
        workspace: workspace, emails: emails, role: workspace.effective_roles.first, invited_by: inviter
      )
    end

    # Users are stored through EmailNormalizer (IDN domains punycoded), so the
    # dedupe key must be the same normalization — not a bare downcase.
    describe "dedupe against normalized storage" do
      it "skips an existing member typed in the Unicode form of a punycoded address" do
        workspace, inviter = workspace_with_inviter
        member = create(:user, email_address: "user@bücher.de")
        create(:membership, user: member, workspace: workspace)

        result = bulk_invite(workspace, inviter, [ "user@bücher.de" ])

        expect(result).to include(sent: 0, skipped: 1)
        expect(workspace.invitations.count).to eq(0)
      end

      it "skips a pending invitation typed in the other form of the same IDN address" do
        workspace, inviter = workspace_with_inviter
        create(:invitation, invitable: workspace, email: "user@bücher.de", invited_by: inviter)

        result = bulk_invite(workspace, inviter, [ "user@xn--bcher-kva.de" ])

        expect(result).to include(sent: 0, skipped: 1)
        expect(workspace.invitations.count).to eq(1)
      end
    end

    it "creates invitations for valid emails and returns counts" do
      workspace, inviter = workspace_with_inviter

      result = bulk_invite(workspace, inviter, [ "alice@example.com", "bob@example.com" ])

      expect(result[:sent]).to eq(2)
      expect(result[:skipped]).to eq(0)
      expect(workspace.invitations.count).to eq(2)
    end

    # C8: the raw textarea string is bulk_invite!'s to parse — both invite
    # forms hand it over verbatim instead of duplicating the split/strip.
    describe "raw-string email list" do
      it "splits on newlines and commas, stripping whitespace" do
        workspace, inviter = workspace_with_inviter

        result = bulk_invite(workspace, inviter, "alice@example.com, bob@example.com\n  carol@example.com  ")

        expect(result[:sent]).to eq(3)
        expect(result[:skipped]).to eq(0)
        expect(workspace.invitations.pluck(:email))
          .to contain_exactly("alice@example.com", "bob@example.com", "carol@example.com")
      end

      it "ignores blank entries from stray separators" do
        workspace, inviter = workspace_with_inviter

        result = bulk_invite(workspace, inviter, ",\n alice@example.com ,,\n\n")

        expect(result[:sent]).to eq(1)
        expect(result[:skipped]).to eq(0)
      end

      it "treats an all-separator string as an empty list" do
        workspace, inviter = workspace_with_inviter

        result = bulk_invite(workspace, inviter, " ,\n, ")

        expect(result).to eq(sent: 0, skipped: 0, over_limit: false)
      end
    end

    it "skips invalid email formats" do
      workspace, inviter = workspace_with_inviter

      result = bulk_invite(workspace, inviter, [ "not-an-email", "valid@example.com" ])

      expect(result[:sent]).to eq(1)
      expect(result[:skipped]).to eq(1)
    end

    it "skips emails that are already workspace members" do
      workspace, inviter = workspace_with_inviter
      existing_user = create(:user, email_address: "member@example.com")
      create(:membership, user: existing_user, workspace: workspace)

      result = bulk_invite(workspace, inviter, [ "member@example.com", "new@example.com" ])

      expect(result[:sent]).to eq(1)
      expect(result[:skipped]).to eq(1)
    end

    it "skips emails with pending invitations" do
      workspace, inviter = workspace_with_inviter
      workspace.invitations.create!(
        email: "pending@example.com",
        role: workspace.effective_roles.first,
        invited_by: inviter,
        expires_at: 7.days.from_now
      )

      result = bulk_invite(workspace, inviter, [ "pending@example.com", "new@example.com" ])

      expect(result[:sent]).to eq(1)
      expect(result[:skipped]).to eq(1)
    end

    it "queues invitation mailers" do
      workspace, inviter = workspace_with_inviter

      expect {
        bulk_invite(workspace, inviter, [ "alice@example.com" ])
      }.to have_enqueued_mail(InvitationMailer, :invite)
    end

    it "skips an email whose pending invitation was created concurrently instead of aborting the batch" do
      workspace, inviter = workspace_with_inviter
      workspace.invitations.create!(
        email: "raced@example.com", role: workspace.effective_roles.first, invited_by: inviter,
        expires_at: 7.days.from_now
      )
      # The lost race: only this call's `acceptable` preload misses the real
      # row, so create! still trips the pending_live unique index.
      invitations = workspace.invitations
      allow(workspace).to receive(:invitations).and_return(invitations)
      allow(invitations).to receive(:acceptable).and_return(Invitation.none)

      result = bulk_invite(workspace, inviter, [ "raced@example.com", "fresh@example.com" ])

      expect(result[:sent]).to eq(1)
      expect(result[:skipped]).to eq(1)
      expect(Invitation.where(email: "raced@example.com").count).to eq(1)
    end
  end

  describe "member-invite role requirement (regression for client-variant change)" do
    it "still requires a role for a normal (non-client) workspace invite" do
      invitation = build(:invitation, role: nil)

      expect(invitation).not_to be_valid

      expect(invitation.errors[:role]).to be_present
    end

    it "accepts a member invite with a role and creates a membership" do
      workspace = create(:workspace)
      role = Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
      invitation = create(:invitation, invitable: workspace, role: role)
      user = create(:user, :with_zero_workspaces)

      expect { invitation.accept!(user) }.to change { workspace.memberships.kept.count }.by(1)
    end
  end
end
