require "rails_helper"

RSpec.describe WorkspaceJoinLink, type: :model do
  def issue_link(workspace: create(:workspace), created_by: create(:user), **attributes)
    WorkspaceJoinLink.create!(workspace: workspace, created_by: created_by, **attributes)
  end

  describe "creation" do
    it "generates a URL-safe plaintext token exposed once, storing only its digest" do
      link = issue_link

      expect(link.plaintext_token).to be_present
      expect(link.plaintext_token.length).to be >= 20
      expect(link.token_digest).to eq(WorkspaceJoinLink.digest(link.plaintext_token))
    end

    it "does not persist the plaintext token (only the digest is stored)" do
      link = issue_link

      # A fresh load from the DB has the digest but no way back to the plaintext.
      reloaded = WorkspaceJoinLink.find(link.id)

      expect(reloaded.plaintext_token).to be_nil
      expect(reloaded.token_digest).to be_present
    end

    it "requires a workspace" do
      link = WorkspaceJoinLink.new(created_by: create(:user))

      expect(link).not_to be_valid
    end

    it "requires a created_by user" do
      link = WorkspaceJoinLink.new(workspace: create(:workspace))

      expect(link).not_to be_valid
    end
  end

  describe ".digest" do
    it "is a stable SHA256 hex digest of the plaintext" do
      expect(WorkspaceJoinLink.digest("abc")).to eq(Digest::SHA256.hexdigest("abc"))
      expect(WorkspaceJoinLink.digest("abc")).to eq(WorkspaceJoinLink.digest("abc"))
    end
  end

  describe ".find_active" do
    it "finds an active link by its plaintext token" do
      link = issue_link

      found = WorkspaceJoinLink.find_active(link.plaintext_token)

      expect(found).to eq(link)
    end

    it "does not find a revoked link" do
      link = issue_link
      plaintext = link.plaintext_token
      link.revoke!

      found = WorkspaceJoinLink.find_active(plaintext)

      expect(found).to be_nil
    end

    it "returns nil for an unknown token" do
      expect(WorkspaceJoinLink.find_active("nope")).to be_nil
    end
  end

  describe ".find_active_by_digest" do
    it "finds an active link by a parked digest" do
      link = issue_link

      found = WorkspaceJoinLink.find_active_by_digest(link.token_digest)

      expect(found).to eq(link)
    end

    it "skips a revoked link" do
      link = issue_link
      link.revoke!

      found = WorkspaceJoinLink.find_active_by_digest(link.token_digest)

      expect(found).to be_nil
    end
  end

  describe "#admit" do
    def open_join_workspace
      permit_open_join_links
      Role.system_default!("member")
      create(:workspace, personal: false, join_policy: "open_link")
    end

    it "admits the user at the self-join role when the workspace accepts open joins" do
      workspace = open_join_workspace
      link = issue_link(workspace: workspace)
      joiner = create(:user)

      link.admit(joiner)

      membership = workspace.memberships.find_by(user: joiner)
      expect(membership.role.slug).to eq("member")
    end

    # Same seam as an invitation: joining is onboarding, so a link-joiner
    # under :none never lands in the first-run wizard either.
    it "marks the joiner onboarded" do
      link = issue_link(workspace: open_join_workspace)
      joiner = create(:user)

      expect { link.admit(joiner) }.to change { joiner.reload.onboarded? }.from(false).to(true)
    end

    it "is a no-op for a stale link (workspace no longer accepting open joins)" do
      workspace = open_join_workspace
      link = issue_link(workspace: workspace)
      joiner = create(:user)
      workspace.update!(join_policy: "invite")

      expect { link.admit(joiner) }.not_to change { workspace.memberships.count }
    end

    # #689: admit re-reads posture inside its write transaction. Each example changes a
    # second instance of the row, then admits through the first, stale one.
    context "when the posture changed after the link was loaded" do
      it "refuses a link revoked in the meantime" do
        workspace = open_join_workspace
        link = issue_link(workspace: workspace)
        joiner = create(:user)
        stale = WorkspaceJoinLink.find(link.id)
        WorkspaceJoinLink.find(link.id).revoke!

        expect { stale.admit(joiner) }.not_to change { workspace.memberships.count }
      end

      it "refuses a link whose expiry was pulled in and has since passed" do
        workspace = open_join_workspace
        link = issue_link(workspace: workspace)
        joiner = create(:user)
        stale = WorkspaceJoinLink.find(link.id)
        WorkspaceJoinLink.find(link.id).update!(expires_at: 1.day.from_now)

        # Past the shortened expiry, still inside the seven days the stale instance holds.
        travel_to 2.days.from_now do
          expect { stale.admit(joiner) }.not_to change { workspace.memberships.count }
        end
      end

      it "refuses when the workspace's join policy flipped in the meantime" do
        workspace = open_join_workspace
        link = issue_link(workspace: workspace)
        joiner = create(:user)
        stale = WorkspaceJoinLink.find(link.id)
        # Warming the association is what lets this fail without the in-transaction re-check.
        stale.workspace
        Workspace.find(workspace.id).update!(join_policy: "invite")

        expect { stale.admit(joiner) }.not_to change { workspace.memberships.count }
      end
    end

    it "raises Workspace::AlreadyMember for a duplicate join (callers decide how to treat it)" do
      workspace = open_join_workspace
      link = issue_link(workspace: workspace)
      joiner = create(:user)
      create(:membership, workspace: workspace, user: joiner)

      expect { link.admit(joiner) }.to raise_error(Workspace::AlreadyMember)
    end

    # There is no granter on this path, so the joiner is the actor: they are
    # excluded from "someone joined" and oriented by WorkspaceJoinedNotifier.
    it "leaves the joiner out of member-added, notifies the owners, and orients the joiner" do
      workspace = open_join_workspace
      link = issue_link(workspace: workspace)
      owner = create(:user)
      create(:membership, workspace: workspace, user: owner, role: Role.system_default!("owner"))
      joiner = create(:user)
      Noticed::Notification.delete_all

      link.admit(joiner)

      member_added = Noticed::Notification
        .where(type: "WorkspaceMemberAddedNotifier::Notification").map(&:recipient)
      expect(member_added).to contain_exactly(owner)
      expect(
        Noticed::Notification.where(recipient: joiner, type: "WorkspaceJoinedNotifier::Notification").count
      ).to eq 1
    end
  end

  describe "digest uniqueness" do
    it "rejects a duplicate digest" do
      user = create(:user)
      issue_link(created_by: user, token_digest: "fixed-digest-xyz")
      duplicate = WorkspaceJoinLink.new(workspace: create(:workspace), created_by: user, token_digest: "fixed-digest-xyz")

      expect(duplicate).not_to be_valid

      expect(duplicate.errors[:token_digest]).to be_present
    end
  end

  describe "one active link per workspace (DB partial unique index)" do
    it "rejects a second active link for the same workspace" do
      workspace = create(:workspace)
      user = create(:user)
      issue_link(workspace: workspace, created_by: user)

      expect {
        issue_link(workspace: workspace, created_by: user)
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "allows a new active link once the previous one is revoked" do
      workspace = create(:workspace)
      user = create(:user)
      first = issue_link(workspace: workspace, created_by: user)
      first.revoke!

      expect {
        issue_link(workspace: workspace, created_by: user)
      }.not_to raise_error
    end

    it "allows simultaneous active links in different workspaces" do
      user = create(:user)
      issue_link(created_by: user)
      other_workspace = create(:workspace)

      expect {
        issue_link(workspace: other_workspace, created_by: user)
      }.not_to raise_error
    end
  end

  describe ".active scope" do
    it "includes links with no revoked_at and excludes revoked ones" do
      user = create(:user)
      active = issue_link(created_by: user)
      revoked = issue_link(created_by: user, revoked_at: 1.minute.ago)

      expect(WorkspaceJoinLink.active).to include(active)
      expect(WorkspaceJoinLink.active).not_to include(revoked)
    end
  end

  describe "#revoke! and #revoked?" do
    it "stamps revoked_at and reports revoked?" do
      link = issue_link
      expect(link).not_to be_revoked

      freeze_time do
        link.revoke!

        expect(link.revoked_at).to eq(Time.current)
        expect(link).to be_revoked
      end
    end
  end

  describe "#masked_token" do
    it "is a non-secret stub derived from the digest, not the plaintext" do
      link = issue_link

      masked = link.masked_token

      expect(masked).to include(link.token_digest.last(6))
      expect(masked).not_to include(link.plaintext_token)
    end
  end

  describe "expiry (#952)" do
    it "expires seven days after creation" do
      travel_to Time.zone.parse("2026-09-03 12:00") do
        link = create(:workspace_join_link)

        expect(link.expires_at).to eq(7.days.from_now)
      end
    end

    it "is current until revoked, but active only until it expires" do
      link = create(:workspace_join_link)

      travel_to 8.days.from_now do
        expect(WorkspaceJoinLink.current).to include(link)
        expect(WorkspaceJoinLink.active).not_to include(link)
        expect(WorkspaceJoinLink.find_active(link.plaintext_token)).to be_nil
        expect(link).to be_expired
        expect(link).not_to be_active
      end
    end

    it "admits through a fresh link but refuses once it has expired" do
      # An open-link workspace plus a positive-control admit make expiry the only
      # explanation for the second no-op (an invite workspace short-circuits admit).
      permit_open_join_links
      Role.system_default!("member")
      open_workspace = create(:workspace, :open_link)
      link = create(:workspace_join_link, workspace: open_workspace)
      joiner = create(:user)
      latecomer = create(:user)

      # Positive control: the link actually admits while fresh.
      expect { link.admit(joiner) }.to change { open_workspace.memberships.count }.by(1)

      travel_to 8.days.from_now do
        expect { link.admit(latecomer) }.not_to change { open_workspace.memberships.count }
      end
    end
  end
end
