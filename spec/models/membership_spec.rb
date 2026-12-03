require "rails_helper"

# The core's examples; each trait's live beside it under spec/models/membership/.
RSpec.describe Membership, type: :model do
  # SEC-1: a role change is a privilege event — audit it readably (role slugs,
  # not the mutable role_id FK) and in the admin-only feed.
  describe "role-change audit trail" do
    it "records the role slugs by value and routes the event to the admin feed" do
      workspace = create(:workspace)
      actor = create(:user)
      create(:membership, :owner, user: actor, workspace: workspace)
      target = create(:membership, user: create(:user), workspace: workspace)

      acting_as(actor, workspace: workspace) do
        target.change_role!(Role.system_default!("admin"))
      end

      log = ActivityLog.where(trackable: target, action: "membership.updated").order(:id).last
      expect(log.metadata["changes"]["role"]).to eq([ "member", "admin" ])
      expect(log.visibility).to eq("admin")
      expect(log.actor).to eq(actor)
    end
  end

  describe "schema" do
    it "has a last_accessed_at datetime column" do
      expect(Membership.columns_hash["last_accessed_at"].sql_type_metadata.type).to eq(:datetime)
    end

    it "has a composite index on [user_id, last_accessed_at]" do
      indexes = ActiveRecord::Base.connection.indexes("memberships")

      index = indexes.find { |i| i.columns == [ "user_id", "last_accessed_at" ] }

      expect(index).to be_present, "Expected composite index on (user_id, last_accessed_at)"
    end
  end

  describe "validations" do
    it "requires a user" do
      membership = build(:membership, user: nil)

      expect(membership).not_to be_valid
    end

    it "requires a workspace" do
      membership = build(:membership, workspace: nil)

      expect(membership).not_to be_valid
    end

    it "requires a role" do
      membership = build(:membership, role: nil)

      expect(membership).not_to be_valid
    end

    it "enforces one membership per user per workspace" do
      membership = create(:membership)

      duplicate = build(:membership, user: membership.user, workspace: membership.workspace)

      expect(duplicate).not_to be_valid
    end

    it "enforces uniqueness at the DATABASE level too (the concurrency backstop)" do
      membership = create(:membership)
      duplicate = build(:membership, user: membership.user, workspace: membership.workspace)

      # Skips the validation on purpose: two racing admits both pass it, and only the
      # unique index stops the second row.
      expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
    end
  end

  describe "Discardable" do
    # A bare discard! skips the last-owner guard (#1120).
    it "does not expose discard! — removal goes through deactivate!" do
      membership = create(:membership)

      expect { membership.discard! }.to raise_error(NoMethodError, /private method/)
    end

    it "is discarded by deactivate!" do
      membership = create(:membership)

      membership.deactivate!(removed_by: nil)

      expect(membership).to be_discarded
    end
  end

  describe "associations" do
    it "belongs to a user" do
      membership = create(:membership)

      expect(membership.user).to be_a(User)
    end

    it "belongs to a workspace" do
      membership = create(:membership)

      expect(membership.workspace).to be_a(Workspace)
    end

    it "belongs to a role" do
      membership = create(:membership)

      expect(membership.role).to be_a(Role)
    end
  end

  describe "role change" do
    it "changes role" do
      membership = create(:membership)
      admin_role = Role.find_or_create_by!(slug: "admin", workspace_id: nil) { |r| r.name = "Admin" }

      membership.change_role!(admin_role)

      expect(membership.reload.role).to eq(admin_role)
    end
  end

  describe "deactivation" do
    # A racing removal commits between this row's pre-flight check and the
    # post-discard invariant: it lands right behind this row's own UPDATE.
    def with_racing_removal(other)
      raced = false
      remove_other = lambda do |*, payload|
        next if raced || !payload[:sql].start_with?('UPDATE "memberships"')

        raced = true
        Membership.where(id: other.id).update_all(discarded_at: Time.current)
      end

      ActiveSupport::Notifications.subscribed(remove_other, "sql.active_record") { yield }
    end

    it "deactivates a member" do
      workspace = create(:workspace)
      membership = create(:membership, :owner, workspace: workspace)
      create(:membership, :owner, workspace: workspace)

      membership.deactivate!

      expect(membership.reload).to be_discarded
    end

    it "prevents deactivating the last owner" do
      membership = create(:membership, :owner, workspace: create(:workspace))

      expect { membership.deactivate! }.to raise_error(ActiveRecord::RecordInvalid)
    end

    # See /docs/developer/architecture (Concurrency).
    it "rolls back the deactivation if it would leave the workspace ownerless" do
      workspace = create(:workspace)
      owner_a = create(:membership, :owner, workspace: workspace)
      owner_b = create(:membership, :owner, workspace: workspace)

      with_racing_removal(owner_a) do
        expect { owner_b.deactivate! }.to raise_error(ActiveRecord::RecordInvalid)
      end

      expect(owner_b.reload).not_to be_discarded
      expect(
        workspace.memberships.kept.joins(:role).where(roles: { slug: "owner" })
      ).to exist
    end
  end

  # A replayed DELETE reaches MembersController#destroy with a discarded row; it must not
  # remove twice. See /docs/developer/membership-lifecycle.
  describe "deactivation idempotency" do
    def removal_events
      Noticed::Event.where(type: "WorkspaceMemberRemovedNotifier")
    end

    def removal_audit_rows(membership)
      ActivityLog.where(trackable: membership, action: "membership.updated")
    end

    def owner_and_member
      workspace = create(:workspace)
      owner = create(:user)
      create(:membership, :owner, user: owner, workspace: workspace)
      [ owner, create(:membership, workspace: workspace) ]
    end

    it "records one removal and one notification however many times it is called" do
      owner, membership = owner_and_member

      membership.deactivate!(removed_by: owner)
      # Past the notifier's dedup bucket, so a second dispatch would be a real
      # second event rather than a swallowed duplicate.
      travel_to(2.minutes.from_now) { membership.deactivate!(removed_by: owner) }

      expect(removal_events.count).to eq(1)
      expect(removal_audit_rows(membership).count).to eq(1)
    end

    it "leaves the removal timestamp where the first call put it" do
      owner, membership = owner_and_member
      membership.deactivate!(removed_by: owner)
      first_stamp = membership.reload.discarded_at

      travel_to(2.minutes.from_now) { membership.deactivate!(removed_by: owner) }

      expect(membership.reload.discarded_at).to eq(first_stamp)
    end

    it "returns from the second call without writing an audit row" do
      owner, membership = owner_and_member
      membership.deactivate!(removed_by: owner)

      expect {
        travel_to(2.minutes.from_now) { membership.deactivate!(removed_by: owner) }
      }.not_to change { ActivityLog.count }
    end

    # Belt to the return's braces: any other path that re-stamps discarded_at on
    # an already-removed membership must not read as a fresh removal either.
    it "does not treat a re-discard as a new removal" do
      owner, membership = owner_and_member
      membership.deactivate!(removed_by: owner)

      expect {
        travel_to(2.minutes.from_now) { membership.update!(discarded_at: Time.current) }
      }.not_to change { removal_events.count }
    end
  end

  describe "reactivation" do
    it "reactivates a deactivated member" do
      membership = create(:membership)
      membership.deactivate!(removed_by: nil)

      membership.reactivate!

      expect(membership.reload).not_to be_discarded
    end

    # Pins reactivate!'s admission asymmetry: archived workspaces refuse new members
    # but still reactivate existing ones.
    it "reactivates a member even when the workspace is archived" do
      membership = create(:membership)
      membership.deactivate!(removed_by: nil)
      membership.workspace.archive!

      expect { membership.reactivate! }.not_to raise_error

      expect(membership.reload).not_to be_discarded
    end
  end

  describe "max_members enforcement" do
    it "prevents exceeding max_members" do
      # The workspace factory does not auto-create memberships.
      workspace = create(:workspace, max_members: 2)
      create(:membership, :owner, workspace: workspace)
      create(:membership, workspace: workspace)

      third = build(:membership, workspace: workspace)

      expect(third).not_to be_valid
      expect(third.errors[:base]).to be_present
    end

    it "acquires a lock on the workspace during capacity check" do
      workspace = create(:workspace, max_members: 5)
      membership = build(:membership, workspace: workspace)
      allow(workspace).to receive(:lock!).and_call_original

      membership.save

      expect(workspace).to have_received(:lock!).once
    end

    # The post-create invariant is the real capacity guard.
    # See /docs/developer/architecture (Concurrency).
    it "rolls back the create when a racing transaction has filled capacity" do
      workspace = create(:workspace, max_members: 2)
      role = Role.find_or_create_by!(slug: "member", workspace_id: nil) { |r| r.name = "Member" }
      2.times { create(:membership, workspace: workspace) }
      user = create(:user)
      membership = Membership.new(workspace: workspace, user: user, role: role)

      # validate: false stands in for a racer whose pre-flight read stale state.
      expect { membership.save!(validate: false) }.to raise_error(ActiveRecord::RecordInvalid)

      expect(Membership.where(workspace: workspace, user: user)).not_to exist
    end
  end

  describe "scopes" do
    # Names and emails are pinned: .search also matches email_address, and a
    # Faker email could contain another member's first name (#467).
    def alice_bob_carol(workspace)
      alice = create(:membership, :owner, workspace: workspace)
      bob = create(:membership, :admin, workspace: workspace)
      carol = create(:membership, workspace: workspace)
      alice.user.update!(first_name: "Alice", last_name: "Anderson", email_address: "alice.anderson@example.test")
      bob.user.update!(first_name: "Bob", last_name: "Baker", email_address: "bob.baker@example.test")
      carol.user.update!(first_name: "Carol", last_name: "Clark", email_address: "carol.clark@example.test")
      [ alice, bob, carol ]
    end

    describe ".filter_by_role" do
      it "filters by role slug" do
        workspace = create(:workspace)
        alice_membership, bob_membership, = alice_bob_carol(workspace)

        results = workspace.memberships.filter_by_role("owner")

        expect(results).to include(alice_membership)
        expect(results).not_to include(bob_membership)
      end

      it "returns all when role is an empty string" do
        workspace = create(:workspace)
        alice_bob_carol(workspace)

        expect(workspace.memberships.filter_by_role("")).to match_array(workspace.memberships)
      end

      it "returns all when role is nil" do
        workspace = create(:workspace)
        alice_bob_carol(workspace)

        expect(workspace.memberships.filter_by_role(nil)).to match_array(workspace.memberships)
      end
    end

    describe ".filter_by_status" do
      def alice_bob_discarded_carol(workspace)
        alice, bob, carol = alice_bob_carol(workspace)
        carol.update!(discarded_at: Time.current)
        [ alice, bob, carol ]
      end

      it "filters active members" do
        workspace = create(:workspace)
        alice_membership, bob_membership, carol_membership = alice_bob_discarded_carol(workspace)

        results = workspace.memberships.filter_by_status("active")

        expect(results).to include(alice_membership, bob_membership)
        expect(results).not_to include(carol_membership)
      end

      it "filters deactivated members" do
        workspace = create(:workspace)
        alice_membership, _bob, carol_membership = alice_bob_discarded_carol(workspace)

        results = workspace.memberships.filter_by_status("deactivated")

        expect(results).to include(carol_membership)
        expect(results).not_to include(alice_membership)
      end

      it "returns all when status is blank" do
        workspace = create(:workspace)
        alice_bob_discarded_carol(workspace)

        expect(workspace.memberships.filter_by_status("")).to match_array(workspace.memberships)
      end
    end
  end

  # G (SEC-1 follow-up): membership.created previously carried empty metadata —
  # no role, no granter. The grant itself is the privilege event.
  describe "creation audit metadata" do
    it "records the granted role slug" do
      membership = create(:membership, :owner)

      entry = ActivityLog.where(action: "membership.created", trackable: membership).last

      expect(entry).to be_present
      expect(entry.metadata["role"]).to eq("owner")
    end
  end
end
