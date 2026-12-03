require "rails_helper"

RSpec.describe "Invitation suppression schema", type: :model do
  include ActiveJob::TestHelper

  def raw_invitation!(email:, invitable:, invited_by:, suppressed_at: nil)
    invitation = build(:invitation, email: email, invitable: invitable, invited_by: invited_by)
    invitation.suppressed_at = suppressed_at
    invitation.save!(validate: false)
    invitation
  end

  describe "invitation_blocks uniqueness (P1 — reaches the index, not the validation)" do
    it "rejects a duplicate (email, inviter) pair at the database" do
      row = { inviter_id: create(:user).id, email: "dup@example.com",
              created_at: Time.current, updated_at: Time.current }
      InvitationBlock.insert_all!([ row ])

      expect {
        InvitationBlock.insert_all!([ row ])
      }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "pending_live slot (P2)" do
    it "rejects two live pending invitations for the same (email, invitable)" do
      workspace = create(:workspace)
      raw_invitation!(email: "live@example.com", invitable: workspace, invited_by: create(:user))
      second_inviter = create(:user)

      expect { raw_invitation!(email: "live@example.com", invitable: workspace, invited_by: second_inviter) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "admits the pair when one row is suppressed" do
      workspace = create(:workspace)
      raw_invitation!(email: "ghosted@example.com", invitable: workspace, invited_by: create(:user),
                      suppressed_at: Time.current)
      second_inviter = create(:user)

      expect { raw_invitation!(email: "ghosted@example.com", invitable: workspace, invited_by: second_inviter) }
        .not_to raise_error
    end
  end

  describe "pending_ghosts slot (P3)" do
    it "rejects two ghosts for the same (email, invitable, inviter)" do
      ghost = { email: "g@example.com", invitable: create(:workspace), invited_by: create(:user),
                suppressed_at: Time.current }
      raw_invitation!(**ghost)

      expect { raw_invitation!(**ghost) }
        .to raise_error(ActiveRecord::RecordNotUnique)
    end

    it "admits a second ghost from a different inviter" do
      workspace = create(:workspace)
      raw_invitation!(email: "g2@example.com", invitable: workspace, invited_by: create(:user),
                      suppressed_at: Time.current)
      second_inviter = create(:user)

      expect {
        raw_invitation!(email: "g2@example.com", invitable: workspace, invited_by: second_inviter,
                        suppressed_at: Time.current)
      }.not_to raise_error
    end
  end

  describe "planner uses pending_live (P4 — the scoped query implies the predicate)" do
    it "names index_invitations_pending_live" do
      relation = Invitation.pending.unsuppressed
                           .where(email: "x@example.com", invitable_type: "Workspace", invitable_id: create(:workspace).id)

      # to_sql, not Relation#explain: bound parameters hide the partial index's predicate
      # from SQLite. Dropping `unsuppressed` still turns this red.
      plan = ActiveRecord::Base.connection.explain(relation.to_sql)

      expect(plan).to include("index_invitations_pending_live")
    end
  end

  describe "deliverability predicates" do
    it "has_invitee? is the exact complement of magic_link? (T26 half)" do
      expect(create(:invitation)).to have_attributes(has_invitee?: true, magic_link?: false)
      expect(create(:invitation, :magic_link)).to have_attributes(has_invitee?: false, magic_link?: true)
    end

    it "deliverable? is false once the address is blocked" do
      open_invite = create(:invitation)
      expect(open_invite).to be_deliverable

      create(:invitation_block, inviter: open_invite.invited_by, email: open_invite.email)

      expect(open_invite).not_to be_deliverable
    end

    it "deliverable? is false for a magic link" do
      expect(create(:invitation, :magic_link)).not_to be_deliverable
    end

    it "keeps the unsuppressed scope in step with suppressed? (T26 half)" do
      live = create(:invitation)
      ghost = create(:invitation, :suppressed)

      expect(live).not_to be_suppressed
      expect(ghost).to be_suppressed
      expect(Invitation.unsuppressed).to include(live)
      expect(Invitation.unsuppressed).not_to include(ghost)
    end
  end

  describe "ghost redeemability (T10, invariant I2)" do
    it "a suppressed invitation still reads as acceptable" do
      ghost = create(:invitation, :suppressed)

      expect(ghost).to be_acceptable
      expect(Invitation.acceptable).to include(ghost)
    end

    it "a suppressed invitation is still acceptable by token" do
      ghost = create(:invitation, :suppressed)
      user = create(:user)

      expect { Invitation.consume!(token: ghost.token, user: user) }
        .to change { ghost.reload.status }.from("pending").to("accepted")
    end
  end

  describe "#suppress_delivery! (T17, invariant I4)" do
    it "stamps callback-free: zero new workspace-visible rows" do
      invitation = create(:invitation)
      feed = ActivityLog.visible.for_workspace(invitation.resolved_workspace)
                        .where(trackable: invitation)

      expect { invitation.suppress_delivery!(mailer_action: "invite") }
        .not_to change { feed.count }

      expect(Invitation.find(invitation.id)).to be_suppressed
    end

    it "writes exactly one admin row per attempt, with no address in metadata" do
      invitation = create(:invitation)

      2.times { invitation.suppress_delivery!(mailer_action: "invite") }

      rows = ActivityLog.where(action: "invitation.delivery_suppressed", trackable: invitation)
      expect(rows.count).to eq(2)
      expect(rows.pluck(:visibility).uniq).to eq([ "admin" ])
      expect(rows.first.workspace_id).to eq(invitation.resolved_workspace.id)
      expect(rows.first.metadata).to eq({ "mailer_action" => "invite" })
      expect(rows.map(&:metadata).map(&:to_json).join).not_to include(invitation.email)
    end

    it "survives a ghost collision: restores the in-memory attribute and still records" do
      invitation = create(:invitation)
      # The live row first, then a ghost in its (email, invitable, inviter) slot, so
      # stamping collides; only a validation-free save places the ghost second.
      ghost = raw_invitation!(email: invitation.email, invitable: invitation.invitable,
                              invited_by: invitation.invited_by, suppressed_at: Time.current)

      expect { invitation.suppress_delivery!(mailer_action: "invite") }.not_to raise_error

      expect(invitation.suppressed?).to be(false)                    # in-memory un-lied
      expect(Invitation.find(invitation.id)).not_to be_suppressed    # row still live
      expect(ActivityLog.where(action: "invitation.delivery_suppressed",
                               trackable: invitation).count).to eq(1) # the attempt WAS suppressed
      expect(ghost.reload).to be_suppressed
    end
  end

  describe "#decline_and_block!" do
    it "declines once and notifies the inviter exactly once (T7, invariant I1)" do
      invitation = create(:invitation)

      expect { invitation.decline_and_block! }
        .to change { Noticed::Event.where(type: "WorkspaceInvitationDeclinedNotifier",
                                          record: invitation).count }.by(1)

      expect(invitation.reload).to be_declined
      expect(InvitationBlock.exists?(inviter_id: invitation.invited_by_id, email: invitation.email)).to be(true)
    end

    it "refuses a magic-link invitation before any write (T8)" do
      bearer = create(:invitation, :magic_link)

      expect { bearer.decline_and_block! }.to raise_error(ArgumentError)

      expect(InvitationBlock.count).to eq(0)
    end

    it "keeps the block when the decline is raced (T9, #675 shape)" do
      invitation = create(:invitation)
      stale = Invitation.find(invitation.id)
      invitation.accept!(create(:user))

      expect { stale.decline_and_block! }.to raise_error(ActiveRecord::RecordInvalid)

      expect(InvitationBlock.exists?(inviter_id: invitation.invited_by_id, email: invitation.email)).to be(true)
      expect(invitation.reload).to be_accepted
    end
  end

  describe ".bulk_invite! with blocks (T15, T16)" do
    def bulk_invite(workspace, inviter, emails)
      role = Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
      Invitation.bulk_invite!(workspace: workspace, emails: emails, role: role, invited_by: inviter)
    end

    it "creates a blocked target stamped, counts it sent, and delivers nothing" do
      inviter = create(:user)
      create(:invitation_block, inviter: inviter, email: "blocked@example.com")
      workspace = create(:workspace)

      # Mixed case on purpose: `normalizes` must apply to the preload's finder values.
      result = bulk_invite(workspace, inviter, [ "Blocked@Example.COM", "open@example.com" ])

      expect(result).to include(sent: 2, skipped: 0)
      # Asserted before any mailer job runs: the delivery guard also stamps, once performed.
      expect(Invitation.find_by(email: "blocked@example.com")).to be_suppressed
      # only: — the queued CheckGravatarJob does network I/O the suite disallows.
      perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
      expect(ActionMailer::Base.deliveries.map(&:to).flatten).to eq([ "open@example.com" ])
    end

    it "collides a blocked re-invite into the existing ghost — skipped, no new row" do
      inviter = create(:user)
      create(:invitation_block, inviter: inviter, email: "again@example.com")
      workspace = create(:workspace)
      bulk_invite(workspace, inviter, [ "again@example.com" ])

      result = nil
      expect {
        result = bulk_invite(workspace, inviter, [ "again@example.com" ])
      }.not_to change { Invitation.where(email: "again@example.com").count }

      # skipped, not sent: counting it sent would be an oracle for "blocked" (invariant I3).
      expect(result).to include(sent: 0, skipped: 1)
    end

    it "lets an unblocked admin invite an address another inviter ghosted (T16)" do
      workspace = create(:workspace)
      create(:invitation, :suppressed, email: "shared@example.com",
             invitable: workspace, invited_by: create(:user))
      other_admin = create(:user)

      result = bulk_invite(workspace, other_admin, [ "shared@example.com" ])

      expect(result).to include(sent: 1, skipped: 0)
    end
  end

  # The single-create counterpart to T15's bulk symmetry. A ghost vacates the
  # `pending_live` slot, so a blocked re-invite used to SUCCEED on paths where
  # an unblocked one was refused — the flash difference is a block oracle
  # (invariant I3). Flash-level pins live with the request specs for each path.
  describe "single-create re-invite symmetry (invariant I3)" do
    def clientside_project
      create(:project, clientside_enabled: true)
    end

    it "refuses a blocked client re-invite exactly as it refuses an unblocked one" do
      inviter = create(:user)
      create(:invitation_block, inviter: inviter, email: "blocked@bigco.com")
      project = clientside_project

      outcomes = %w[blocked@bigco.com open@bigco.com].map do |email|
        Invitation.invite_client!(project: project, email: email,
                                  invited_by: inviter)
        # The mailer guard stamps the blocked row, freeing the live slot. only:,
        # because CheckGravatarJob does network I/O the suite disallows.
        perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)

        raised = nil
        expect {
          Invitation.invite_client!(project: project, email: email,
                                    invited_by: inviter)
        }.to raise_error { |e| raised = e.class }
        [ raised, project.invitations.where(email: email).count ]
      end

      expect(outcomes.first).to eq(outcomes.last)
      expect(outcomes.first).to eq([ ActiveRecord::RecordNotUnique, 1 ])
    end

    # The pending_live index is expiry-blind, so a narrower pre-check reopens the
    # block oracle once a blocked invite expires.
    it "refuses a re-invite the same way once row 1 is pending but expired" do
      inviter = create(:user)
      create(:invitation_block, inviter: inviter, email: "stale@bigco.com")
      project = clientside_project

      outcomes = %w[stale@bigco.com fresh@bigco.com].map do |email|
        first = Invitation.invite_client!(project: project, email: email,
                                          invited_by: inviter)
        # Stamps the blocked row. only:, because CheckGravatarJob does network
        # I/O the suite disallows.
        perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)
        first.update_column(:expires_at, 1.day.ago) # callback-free: fixture aging

        raised = nil
        begin
          Invitation.invite_client!(project: project, email: email,
                                    invited_by: inviter)
        rescue StandardError => e
          raised = e.class
        end
        [ raised, project.invitations.where(email: email).count ]
      end

      # Anchored to literals on BOTH sides: comparing the two to each other
      # passes vacuously if they regress together.
      expect(outcomes).to eq([ [ ActiveRecord::RecordNotUnique, 1 ],
                               [ ActiveRecord::RecordNotUnique, 1 ] ])
    end

    it "sees this inviter's own ghost but never a stranger's (T16 preserved)" do
      inviter = create(:user)
      project = clientside_project
      create(:invitation, :suppressed, email: "ghost@example.com",
             invitable: project, invited_by: inviter)
      stranger = create(:user)

      # Mixed case: the rule must compare against the normalized stored value.
      expect(Invitation.already_invited?(invitable: project, email: "Ghost@Example.COM",
                                         invited_by: inviter)).to be(true)
      expect(Invitation.already_invited?(invitable: project, email: "ghost@example.com",
                                         invited_by: stranger)).to be(false)
    end
  end

  # Invitation::Suppression's block-confirmation token, moved from invitation_spec.rb (#1003).
  describe "block confirmation token (#951)" do
    def invitation_with_block_token
      invitation = create(:invitation)
      [ invitation, invitation.generate_token_for(:block_confirmation) ]
    end

    it "round-trips while the invitation is pending" do
      invitation, token = invitation_with_block_token

      expect(Invitation.find_by_token_for(:block_confirmation, token)).to eq(invitation)
    end

    it "dies when the status changes, however it changes" do
      invitation, token = invitation_with_block_token

      invitation.decline!

      expect(Invitation.find_by_token_for(:block_confirmation, token)).to be_nil
    end

    it "survives a resend, which rotates the invitation token but not the invitation" do
      invitation, token = invitation_with_block_token

      invitation.resend!

      expect(Invitation.find_by_token_for(:block_confirmation, token)).to eq(invitation)
    end

    it "expires with the invitation's own lifetime" do
      _invitation, token = invitation_with_block_token

      travel_to(Invitation::BLOCK_TOKEN_LIFETIME.from_now + 1.minute) do
        expect(Invitation.find_by_token_for(:block_confirmation, token)).to be_nil
      end
    end
  end
end
