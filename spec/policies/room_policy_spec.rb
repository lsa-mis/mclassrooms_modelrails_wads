require "rails_helper"

# MiClassrooms Phase 5 Task 3 (Brief §14.1): RoomPolicy is now
# RoleResolver-driven — a single room_matrix table (admin / editor-in-unit /
# editor-in-another-unit / plain viewer) drives every action-method example,
# replacing the phase-3/4 viewer-only assumptions (index?/show? used to be
# "any signed-in user" — see git history for the superseded examples). The
# Scope tests below are unchanged from phase 3: RoomPolicy::Scope#resolve is
# still the safe default for every caller including admins, widened only via
# #resolve_including_inactive behind the admin-only view_inactive? gate.
RSpec.describe RoomPolicy do
  # Brief §14.1 verbatim. Columns: admin, editor-in-unit, editor-other-unit, viewer.
  room_matrix = [
    [ :show?,               :room_in_unit,        true,  true,  true,  true  ],
    [ :show?,               :hidden_room_in_unit, true,  false, false, false ],
    [ :update?,             :room_in_unit,        true,  true,  false, false ],
    [ :update?,             :room_other_unit,     true,  false, true,  false ],
    [ :update?,             :room_no_unit,        true,  false, false, false ],
    [ :update?,             :hidden_room_in_unit, true,  false, false, false ],
    [ :hide?,               :room_in_unit,        true,  true,  false, false ],
    [ :hide?,               :room_no_unit,        true,  false, false, false ],
    [ :unhide?,             :hidden_room_in_unit, true,  false, false, false ],
    [ :manage_media?,       :room_in_unit,        true,  false, false, false ],
    [ :destroy_attachment?, :room_in_unit,        true,  false, false, false ],
    [ :create?,             :room_in_unit,        false, false, false, false ],
    [ :destroy?,            :room_in_unit,        false, false, false, false ]
  ]

  room_users = %i[admin_user editor_user other_editor_user viewer_user]

  room_matrix.each do |action, record_name, *expected|
    room_users.each_with_index do |user_name, i|
      it "#{action} on #{record_name} is #{expected[i]} for #{user_name}" do
        cast = role_matrix
        policy = described_class.new(cast.public_send(user_name), matrix_record(cast, record_name))
        expect(policy.public_send(action)).to be expected[i]
      end
    end
  end

  # Whole-branch review M-6: the matrix above pins hide? on a room the
  # editor's own unit still has VISIBLE (true), but no example directly
  # covers the one-way-hide guard itself — a unit editor re-attempting
  # hide? on a room already hidden (visible_record? false). Behavior is
  # already correct (RoomPolicy#hide? requires visible_record? for a
  # non-admin); this just pins it.
  describe "#hide? guards against re-hiding an already-hidden room" do
    it "denies a unit editor hiding a room in their own unit that is already hidden" do
      cast = role_matrix
      policy = described_class.new(cast.editor_user, cast.hidden_room_in_unit)
      expect(policy.hide?).to be false
    end
  end

  # edit?/floor_plan? mirror update?/show? exactly (ApplicationPolicy's own
  # new?/edit? aliasing convention) — not in the §14.1 matrix table itself,
  # but pinned here so the aliasing doesn't silently drift from its target.
  describe "#edit? / #floor_plan? aliasing" do
    it "edit? mirrors update? for every actor" do
      room_users.each do |user_name|
        policy = described_class.new(role_matrix.public_send(user_name), create(:room))
        expect(policy.edit?).to eq(policy.update?)
      end
    end

    it "floor_plan? mirrors show? for every actor" do
      room_users.each do |user_name|
        policy = described_class.new(role_matrix.public_send(user_name), create(:room))
        expect(policy.floor_plan?).to eq(policy.show?)
      end
    end
  end

  # Not in the §14.1 matrix (it gates RoomsController's admin-only inactive
  # toggle, not a room-record action), but required by
  # RoomsController#base_scope's `authorize Room, :view_inactive?` — kept
  # from the phase-3 spec, adapted to grant.admin? for consistency with every
  # other predicate above.
  describe "#view_inactive?" do
    it "allows an admin" do
      expect(described_class.new(role_matrix.admin_user, Room).view_inactive?).to be true
    end

    it "denies a viewer" do
      expect(described_class.new(role_matrix.viewer_user, Room).view_inactive?).to be false
    end
  end

  # MiClassrooms Phase 3 Task 1: RoomPolicy::Scope's airtightness tests,
  # carried over unchanged by Task 5 Task 3's matrix rewrite —
  # RoomsController#index relies on both #resolve and
  # #resolve_including_inactive, and neither method's behavior changed in
  # this task (only the action-method predicates above did).
  describe RoomPolicy::Scope do
    def scope_fixtures
      cast = role_matrix
      allow(TenancyConfig).to receive(:shared_workspace).and_return(cast.workspace)
      building = create(:building, workspace: cast.workspace)
      Struct.new(:cast, :listed, :hidden, :not_in_feed, :non_classroom, :no_membership_user).new(
        cast,
        create(:room, building: building, workspace: cast.workspace),
        create(:room, :hidden, building: building, workspace: cast.workspace),
        create(:room, building: building, workspace: cast.workspace, in_feed: false),
        create(:room, building: building, workspace: cast.workspace, room_type: "Office"),
        create(:user)
      )
    end

    describe "#resolve — the safe default for everyone, including admins" do
      it "returns only listed classrooms for a viewer" do
        f = scope_fixtures
        result = described_class.new(f.cast.viewer_user, Room).resolve

        expect(result).to contain_exactly(f.listed)
      end

      it "excludes hidden, not-in-feed, and non-classroom rooms for a viewer" do
        f = scope_fixtures
        result = described_class.new(f.cast.viewer_user, Room).resolve

        expect(result).not_to include(f.hidden, f.not_in_feed, f.non_classroom)
      end

      it "is also the safe default for an admin — the toggle requires resolve_including_inactive" do
        f = scope_fixtures
        result = described_class.new(f.cast.admin_user, Room).resolve

        expect(result).to contain_exactly(f.listed)
      end

      it "returns only listed classrooms for a signed-in user with no membership" do
        f = scope_fixtures
        result = described_class.new(f.no_membership_user, Room).resolve

        expect(result).to contain_exactly(f.listed)
      end
    end

    describe "#resolve_including_inactive" do
      it "expands to hidden and not-in-feed classrooms for an admin, but never non-classroom rooms" do
        f = scope_fixtures
        result = described_class.new(f.cast.admin_user, Room).resolve_including_inactive

        expect(result).to contain_exactly(f.listed, f.hidden, f.not_in_feed)
      end

      # Teeth: a non-admin calling the admin-only expansion directly (e.g. a
      # controller bug, or a crafted param bypassing the authorize check)
      # must still land on the safe default — never the inactive set.
      it "falls back to the safe default for a viewer" do
        f = scope_fixtures
        result = described_class.new(f.cast.viewer_user, Room).resolve_including_inactive

        expect(result).to contain_exactly(f.listed)
      end

      it "falls back to the safe default for a signed-in user with no membership" do
        f = scope_fixtures
        result = described_class.new(f.no_membership_user, Room).resolve_including_inactive

        expect(result).to contain_exactly(f.listed)
      end

      it "falls back to the safe default for a nil (signed-out) user" do
        f = scope_fixtures
        result = described_class.new(nil, Room).resolve_including_inactive

        expect(result).to contain_exactly(f.listed)
      end
    end

    it "never leaks rooms from another workspace" do
      f = scope_fixtures
      other_workspace = create(:workspace)
      other_building = create(:building, workspace: other_workspace)
      create(:room, building: other_building, workspace: other_workspace)

      expect(described_class.new(f.cast.admin_user, Room).resolve_including_inactive)
        .to contain_exactly(f.listed, f.hidden, f.not_in_feed)
    end
  end
end
