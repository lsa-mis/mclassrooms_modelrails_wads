require "rails_helper"

# Membership::Announcements's examples. A concern trait is not instantiated, so its
# examples describe the model; this file is scoped by directory to the trait.
RSpec.describe Membership, type: :model do
  # Wiring coverage: drive the model state change and assert the notifier
  # actually fires. The notifiers themselves are specced in spec/notifiers/;
  # without these, the after_*_commit registrations could be deleted and the
  # suite would stay green.
  describe "notification wiring" do
    def workspace_with_owner
      owner = create(:user)
      workspace = create(:workspace)
      [ workspace, owner, create(:membership, :owner, user: owner, workspace: workspace) ]
    end

    def workspace_member(workspace)
      create(:membership, user: create(:user), workspace: workspace)
    end

    def expect_reported_failure(action)
      expect(Rails.error).to have_received(:report).with(
        kind_of(StandardError),
        hash_including(handled: true, context: hash_including(action: action))
      ).once
    end

    describe "member added (after_create_commit)" do
      it "notifies the added user and the existing owner" do
        workspace, owner, = workspace_with_owner
        member = create(:user)

        membership = create(:membership, user: member, workspace: workspace)

        event = Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").last
        expect(event).to be_present
        expect(event.record).to eq(membership)
        expect(event.notifications.includes(:recipient).map(&:recipient)).to contain_exactly(member, owner)
      end

      it "does not notify when seeding a workspace's first owner" do
        member = create(:user)
        fresh_workspace = create(:workspace)

        expect {
          create(:membership, :owner, user: member, workspace: fresh_workspace)
        }.not_to change { Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").count }
      end

      it "excludes the actor who performed the add" do
        workspace, owner, = workspace_with_owner
        member = create(:user)

        workspace.admit(member, role: Role.system_default!("member"), granted_by: owner)

        event = Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").last
        expect(event.notifications.map(&:recipient)).to eq([ member ])
      end

      # #935: this fan-out is best-effort — a raising notifier must not turn a
      # committed membership into a 500.
      it "still adds the member when the notifier raises" do
        workspace, = workspace_with_owner
        member = create(:user)
        allow(WorkspaceMemberAddedNotifier).to receive(:with).and_raise(StandardError, "boom")
        allow(Rails.error).to receive(:report)

        membership = nil
        expect {
          membership = create(:membership, user: member, workspace: workspace)
        }.not_to raise_error

        expect(membership.reload).to be_persisted
        expect_reported_failure("member_added")
      end
    end

    # #933. Covered here, not in the notifier spec: these pin the CALLBACK wiring
    # (actor as argument, direction of the change, surviving a broken notifier).
    describe "member removed (after_update_commit)" do
      it "hands the notifier the actor the caller named, without reading Current" do
        workspace, owner, = workspace_with_owner
        membership = workspace_member(workspace)

        membership.deactivate!(removed_by: owner)

        event = Noticed::Event.where(type: "WorkspaceMemberRemovedNotifier").last
        expect(event).to be_present
        expect(event.record).to eq(membership)
        expect(event.reload.params[:actor]).to eq(owner)
      end

      it "leaves the actor nil when the caller names none" do
        workspace, = workspace_with_owner
        membership = workspace_member(workspace)

        membership.deactivate!

        event = Noticed::Event.where(type: "WorkspaceMemberRemovedNotifier").last
        expect(event.reload.params[:actor]).to be_nil
      end

      it "does not reuse an earlier actor when a later removal names none" do
        workspace, owner, = workspace_with_owner
        membership = workspace_member(workspace)
        membership.deactivate!(removed_by: owner)
        membership.reactivate!(granted_by: owner)

        # Past the one-minute idempotency bucket, so the second removal is a
        # new event rather than a dedup drop of the first.
        travel_to(2.minutes.from_now) { membership.deactivate! }

        event = Noticed::Event.where(type: "WorkspaceMemberRemovedNotifier").order(:created_at).last
        expect(event.reload.params[:actor]).to be_nil
      end

      # Same best-effort posture the rest of the notification wiring has: the
      # business write is not hostage to the fan-out.
      it "still removes the member when the notifier raises" do
        workspace, owner, = workspace_with_owner
        membership = workspace_member(workspace)
        allow(WorkspaceMemberRemovedNotifier).to receive(:with).and_raise(StandardError, "boom")

        expect { membership.deactivate!(removed_by: owner) }.not_to raise_error

        expect(membership.reload).to be_discarded
      end
    end

    # Re-admission is an undiscard, not a create, so after_create_commit never
    # fires. Covered here because the bug was in the callback wiring.
    describe "member re-admitted (after_update_commit)" do
      include ActiveJob::TestHelper

      def removed_member_scene
        workspace, owner, = workspace_with_owner
        membership = workspace_member(workspace)
        membership.deactivate!
        Noticed::Notification.delete_all
        Noticed::Event.delete_all
        ActionMailer::Base.deliveries.clear
        clear_enqueued_jobs
        [ workspace, owner, membership ]
      end

      it "notifies the re-admitted member and the owners on Membership#reactivate!" do
        _workspace, owner, membership = removed_member_scene
        member = membership.user

        expect {
          membership.reactivate!
        }.to change { Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").count }.by(1)

        event = Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").last
        expect(event.record).to eq(membership)
        expect(event.notifications.includes(:recipient).map(&:recipient)).to contain_exactly(member, owner)
      end

      it "excludes the actor who performed the re-admission" do
        _workspace, owner, membership = removed_member_scene
        member = membership.user

        membership.reactivate!(granted_by: owner)

        event = Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").last
        expect(event.notifications.map(&:recipient)).to eq([ member ])
      end

      it "notifies through Workspace#admit's undiscard branch too, minus the actor" do
        workspace, owner, membership = removed_member_scene
        member = membership.user

        workspace.admit(member, role: Role.system_default!("member"), granted_by: owner)

        event = Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").last
        expect(event).to be_present
        expect(event.notifications.map(&:recipient)).to eq([ member ])
      end

      # WorkspaceMemberAddedNotifier's email, not WelcomeNotifier's — that one
      # is the account's day-one notice and has no email leg at all.
      it "sends the re-admitted member WorkspaceMemberAddedNotifier's email, as a fresh add would" do
        _workspace, _owner, membership = removed_member_scene
        member = membership.user

        perform_enqueued_jobs(only: Noticed::EventJob) { membership.reactivate! }
        perform_enqueued_jobs(only: Noticed::DeliveryMethods::Email)
        perform_enqueued_jobs(only: ActionMailer::MailDeliveryJob)

        expect(ActionMailer::Base.deliveries.flat_map(&:to)).to eq([ member.email_address ])
      end

      it "does not notify on deactivation" do
        _workspace, _owner, membership = removed_member_scene
        membership.reactivate!
        Noticed::Event.delete_all

        expect {
          membership.deactivate!
        }.not_to change { Noticed::Event.where(type: "WorkspaceMemberAddedNotifier").count }
      end

      # #935: same best-effort posture as the fresh-add path above — it is the
      # same underlying callback, reached through the undiscard branch.
      it "still re-admits the member when the notifier raises" do
        _workspace, _owner, membership = removed_member_scene
        allow(WorkspaceMemberAddedNotifier).to receive(:with).and_raise(StandardError, "boom")
        allow(Rails.error).to receive(:report)

        expect { membership.reactivate! }.not_to raise_error

        expect(membership.reload).not_to be_discarded
        expect_reported_failure("member_added")
      end

      # #929: two instances of one discarded row stand in for two racing requests;
      # a two-thread spec on SQLite would only prove the writer lock.
      describe "a second re-admission of the same row" do
        def reactivation_rows(membership)
          ActivityLog.where(action: "membership.updated", trackable: membership)
            .select { |row| row.display_action == "membership.reactivated" }
        end

        it "dispatches one re-admit notification and writes one audit row" do
          _workspace, _owner, membership = removed_member_scene
          ActivityLog.where(trackable: membership).delete_all
          first = Membership.find(membership.id)
          second = Membership.find(membership.id)
          # The dispatch, not the event count: the minute-bucket key collapses a
          # second event, so counting would pass for the wrong reason (#928).
          allow(WorkspaceMemberAddedNotifier).to receive(:with).and_call_original

          first.reactivate!
          second.reactivate!

          expect(WorkspaceMemberAddedNotifier).to have_received(:with).once
          expect(reactivation_rows(membership).size).to eq(1)
        end

        # The guard must not turn Workspace#admit's re-admit branch into a
        # silent no-op: admit reaches reactivate! only when the existing
        # membership is discarded, so the guard never fires there.
        it "still reactivates through Workspace#admit's re-admit branch" do
          workspace, owner, membership = removed_member_scene
          member = membership.user
          ActivityLog.where(trackable: membership).delete_all

          expect {
            workspace.admit(member, role: Role.system_default!("member"), granted_by: owner)
          }.to change { membership.reload.kept? }.from(false).to(true)
        end
      end

      # A re-admission is an UPDATE, which track_creation never sees, so the granter
      # needs its own pin. See /docs/developer/membership-lifecycle.
      describe "grant provenance on the audit row" do
        def reactivation_row(membership)
          ActivityLog.where(action: "membership.updated", trackable: membership).last
        end

        def removed_member_scene_without_audit_rows
          scene = removed_member_scene
          ActivityLog.where(trackable: scene.last).delete_all
          scene
        end

        it "records the granter on the re-admission row" do
          _workspace, owner, membership = removed_member_scene_without_audit_rows

          membership.reactivate!(granted_by: owner)

          expect(reactivation_row(membership).metadata["granted_by"]).to eq(owner.id)
        end

        it "records the granter when the re-admission comes through Workspace#admit" do
          workspace, owner, membership = removed_member_scene_without_audit_rows
          member = membership.user

          workspace.admit(member, role: Role.system_default!("member"), granted_by: owner)

          expect(reactivation_row(membership).metadata["granted_by"]).to eq(owner.id)
        end

        it "still records the changed columns alongside it" do
          _workspace, owner, membership = removed_member_scene_without_audit_rows

          membership.reactivate!(granted_by: owner)

          expect(reactivation_row(membership).metadata["changes"]).to have_key("discarded_at")
        end

        it "claims no granter for a re-admission that had none" do
          _workspace, _owner, membership = removed_member_scene_without_audit_rows

          membership.reactivate!

          expect(reactivation_row(membership).metadata).not_to have_key("granted_by")
        end

        it "claims no granter for an ordinary update that is not a re-admission" do
          _workspace, owner, membership = removed_member_scene_without_audit_rows
          membership.reactivate!
          ActivityLog.where(trackable: membership).delete_all
          membership.granted_by = owner

          membership.update!(role: Role.system_default!("admin"))

          expect(reactivation_row(membership).metadata).not_to have_key("granted_by")
        end
      end
    end

    describe "role changed (after_update_commit)" do
      def admin_role
        Role.find_or_create_by!(slug: "admin", workspace_id: nil) { |r| r.name = "Admin" }
      end

      it "notifies the member when their role changes" do
        workspace, = workspace_with_owner
        membership = workspace_member(workspace)
        member = membership.user
        new_role = admin_role

        expect {
          membership.change_role!(new_role)
        }.to change { Noticed::Event.where(type: "WorkspaceRoleChangedNotifier").count }.by(1)

        event = Noticed::Event.where(type: "WorkspaceRoleChangedNotifier").last
        expect(event.notifications.map(&:recipient)).to eq([ member ])
      end

      it "does not notify on a save that leaves the role unchanged" do
        workspace, = workspace_with_owner
        membership = workspace_member(workspace)

        expect {
          membership.update!(last_accessed_at: Time.current)
        }.not_to change { Noticed::Event.where(type: "WorkspaceRoleChangedNotifier").count }
      end

      it "transfer_ownership_to! notifies the promoted member, not the demoted initiator" do
        workspace, _owner, owner_membership = workspace_with_owner
        membership = workspace_member(workspace)
        member = membership.user

        expect {
          owner_membership.transfer_ownership_to!(membership)
        }.to change { Noticed::Event.where(type: "WorkspaceRoleChangedNotifier").count }.by(1)

        event = Noticed::Event.where(type: "WorkspaceRoleChangedNotifier").last
        expect(event.notifications.map(&:recipient)).to eq([ member ])
      end

      # #935: same best-effort posture as the rest of the notification wiring.
      it "still changes the role when the notifier raises" do
        workspace, = workspace_with_owner
        membership = workspace_member(workspace)
        new_role = admin_role
        allow(WorkspaceRoleChangedNotifier).to receive(:with).and_raise(StandardError, "boom")
        allow(Rails.error).to receive(:report)

        expect { membership.change_role!(new_role) }.not_to raise_error

        expect(membership.reload.role).to eq(new_role)
        expect_reported_failure("role_changed")
      end
    end

    # #935: the self-joiner's orientation notice is best-effort too — a
    # raising notifier must not turn the join or the re-admission into a 500.
    describe "self joined (after_create_commit)" do
      it "still creates the membership when the notifier raises" do
        workspace, = workspace_with_owner
        member = create(:user)
        allow(WorkspaceJoinedNotifier).to receive(:with).and_raise(StandardError, "boom")
        allow(Rails.error).to receive(:report)

        membership = nil
        expect {
          membership = create(:membership, user: member, workspace: workspace, self_join: true)
        }.not_to raise_error

        expect(membership.reload).to be_persisted
        expect_reported_failure("self_joined")
      end
    end

    describe "self rejoined (after_update_commit)" do
      it "still re-admits the member when the notifier raises" do
        workspace, = workspace_with_owner
        membership = workspace_member(workspace)
        membership.deactivate!
        allow(WorkspaceJoinedNotifier).to receive(:with).and_raise(StandardError, "boom")
        allow(Rails.error).to receive(:report)

        expect { membership.reactivate!(self_join: true) }.not_to raise_error

        expect(membership.reload).not_to be_discarded
        expect_reported_failure("self_joined")
      end
    end
  end
end
