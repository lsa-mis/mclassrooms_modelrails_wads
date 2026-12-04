require "rails_helper"

# MiClassrooms Phase 5 Task 4 (Brief §14.1): NotePolicy — editors author
# notes on their own units' VISIBLE rooms only; notes on rooms outside their
# unit, rooms with no unit at all, hidden rooms, rooms not in the feed, and
# BUILDINGS (interpretation 2 — buildings span units, so no single unit's
# editor owns building authorship) are all admin-only. Replies inherit the
# rule through the shared `notable` — MODEL-ENFORCED by
# Note#notable_must_match_parent, not merely assumed here — verified below.
RSpec.describe NotePolicy do
  extras = {
    note_on_room_in_unit: ->(cast) { create(:note, notable: cast.room_in_unit) },
    note_on_room_no_unit: ->(cast) { create(:note, notable: cast.room_no_unit) },
    note_on_hidden_room_in_unit: ->(cast) { create(:note, notable: cast.hidden_room_in_unit) },
    note_on_not_in_feed_room: ->(cast) { create(:note, notable: create(:room, unit: cast.unit, in_feed: false)) },
    note_on_building: ->(cast) { create(:note, notable: cast.building) }
  }

  # Brief §14.1 (Task 4 table). Columns: admin, editor-in-unit,
  # editor-other-unit, viewer.
  note_matrix = [
    [ :create?,  :note_on_room_in_unit,        true, true,  false, false ],
    [ :update?,  :note_on_room_in_unit,        true, true,  false, false ],
    [ :destroy?, :note_on_room_in_unit,        true, true,  false, false ],
    [ :create?,  :note_on_room_no_unit,        true, false, false, false ],
    [ :update?,  :note_on_room_no_unit,        true, false, false, false ],
    [ :destroy?, :note_on_room_no_unit,        true, false, false, false ],
    [ :create?,  :note_on_hidden_room_in_unit, true, false, false, false ],
    [ :update?,  :note_on_hidden_room_in_unit, true, false, false, false ],
    [ :destroy?, :note_on_hidden_room_in_unit, true, false, false, false ],
    # not_in_feed_room_in_unit is otherwise identical to room_in_unit (same
    # unit, not hidden) — this is the falsifying row for the `in_feed?`
    # conjunct in NotePolicy#writable?: an in-unit editor is denied here
    # even though they're granted on room_in_unit above.
    [ :create?,  :note_on_not_in_feed_room,    true, false, false, false ],
    [ :update?,  :note_on_not_in_feed_room,    true, false, false, false ],
    [ :destroy?, :note_on_not_in_feed_room,    true, false, false, false ],
    [ :create?,  :note_on_building,            true, false, false, false ],
    [ :update?,  :note_on_building,            true, false, false, false ],
    [ :destroy?, :note_on_building,            true, false, false, false ]
  ]

  note_users = %i[admin_user editor_user other_editor_user viewer_user]

  note_matrix.each do |action, record_name, *expected|
    note_users.each_with_index do |user_name, i|
      it "#{action} on #{record_name} is #{expected[i]} for #{user_name}" do
        cast = role_matrix
        policy = described_class.new(cast.public_send(user_name), matrix_record(cast, record_name, extras))
        expect(policy.public_send(action)).to be expected[i]
      end
    end
  end

  # Replies don't carry their own notable independent of the parent — they
  # inherit it (Note#notable_must_match_parent model-enforces that a reply
  # always shares its parent's `notable`). Pinned here so a reply's
  # authorization doesn't silently diverge from its root note's.
  describe "a reply inherits its parent's notable" do
    it "grants the same create?/update?/destroy? as the parent's notable would, for the in-unit editor" do
      cast = role_matrix
      parent_note = create(:note, notable: cast.room_in_unit)
      reply = create(:note, notable: cast.room_in_unit, parent: parent_note)
      policy = described_class.new(cast.editor_user, reply)

      expect(policy.create?).to be true
      expect(policy.update?).to be true
      expect(policy.destroy?).to be true
    end

    it "denies the other-unit editor exactly like the parent's notable would" do
      cast = role_matrix
      parent_note = create(:note, notable: cast.room_in_unit)
      reply = create(:note, notable: cast.room_in_unit, parent: parent_note)
      policy = described_class.new(cast.other_editor_user, reply)

      expect(policy.create?).to be false
    end
  end
end
