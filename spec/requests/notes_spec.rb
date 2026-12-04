require "rails_helper"

# MiClassrooms Phase 5 Task 7 (Brief §14.1, D15): NotesController — every
# mutation must write the matching note.created/note.updated/note.destroyed
# ActivityLog via Curation::Apply (destroy via the block form, cascading to
# replies), authorize through NotePolicy (admin, or the room's
# assigned-unit editor; buildings stay admin-only — interpretation 2), and
# respond turbo_stream with a reset form + toast ONLY — never the note
# itself, since Note's own Broadcastable wiring is what inserts/replaces/
# removes it for every subscriber, actor included. Mirrors
# spec/requests/rooms_update_spec.rb's tenancy setup (shared-posture stub +
# workspace-scoped fixtures + sign_in) and its membership_with/editor_for
# helpers.
RSpec.describe "Notes", type: :request do
  include ActionView::RecordIdentifier
  def note_params_for(notable, **overrides)
    { notable_type: notable.class.name, notable_id: notable.id, body: "A note body", alert: "0" }.merge(overrides)
  end

  describe "POST /notes" do
    context "as an admin" do
      it "creates a note on a room, audits note.created via Curation::Apply, and resets the form without inserting the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        admin = membership_with("admin")
          sign_in(admin)
        expect {
          post notes_path, params: { note: note_params_for(room_in_unit) }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1).and change(Note, :count).by(1)

        expect(response).to have_http_status(:ok)

        log = ActivityLog.last
        expect(log.action).to eq("note.created")
        expect(log.trackable).to eq(Note.last)
        expect(log.actor).to eq(admin)

        # No double-insert: the turbo_stream response resets the create form
        # (present) but never renders the just-created note's own body.
        expect(response.body).to include("form")
        expect(response.body).not_to include("A note body")
      end

      it "creates a note on a building (admin-only, interpretation 2)" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        admin = membership_with("admin")
          sign_in(admin)
        expect {
          post notes_path, params: { note: note_params_for(building) }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1)

        expect(ActivityLog.last.action).to eq("note.created")
        expect(Note.last.notable).to eq(building)
      end

      it "creates a reply to a root note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        admin = membership_with("admin")
          sign_in(admin)
        root = create(:note, notable: room_in_unit, workspace: workspace)

        expect {
          post notes_path, params: { note: note_params_for(room_in_unit, parent_id: root.id) }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1)

        expect(ActivityLog.last.action).to eq("note.created")
        expect(Note.last.parent).to eq(root)
      end

      it "rejects a reply-to-a-reply with 422 (Note#parent_must_be_root)" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        admin = membership_with("admin")
          sign_in(admin)
        root = create(:note, notable: room_in_unit, workspace: workspace)
        reply = create(:note, notable: room_in_unit, workspace: workspace, parent: root)

        expect {
          post notes_path, params: { note: note_params_for(room_in_unit, parent_id: reply.id) }, as: :turbo_stream
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_content)
      end

      it "re-renders the create form in place with the body error and the alert choice kept" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        admin = membership_with("admin")
          sign_in(admin)
        expect {
          post notes_path, params: { note: note_params_for(room_in_unit, body: "", alert: "1") }, as: :turbo_stream
        }.not_to change(Note, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(%(target="#{dom_id(room_in_unit, :new_note)}"))
        expect(response.body).to include(%(id="#{dom_id(room_in_unit, :new_note)}_note_body-error"))
        checkbox = Nokogiri::HTML(response.body).at_css(%(input[type="checkbox"][name="note[alert]"]))
        expect(checkbox["checked"]).to eq("checked")
      end
    end

    context "as the room's assigned-unit editor" do
      it "creates a note on their own unit's room" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        editor = editor_for(unit)
          sign_in(editor)
        expect {
          post notes_path, params: { note: note_params_for(room_in_unit) }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1)

        expect(ActivityLog.last.action).to eq("note.created")
        expect(ActivityLog.last.actor).to eq(editor)
      end

      it "is denied creating a note on a building" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        editor = editor_for(unit)
          sign_in(editor)
        expect {
          post notes_path, params: { note: note_params_for(building) }
        }.not_to change(ActivityLog, :count)

        expect(response).to redirect_to(find_a_room_path)
      end

      it "is denied creating a note on another unit's room" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        editor = editor_for(unit)
          sign_in(editor)
        expect {
          post notes_path, params: { note: note_params_for(room_other_unit) }
        }.not_to change(ActivityLog, :count)

        expect(response).to redirect_to(find_a_room_path)
      end
    end

    context "as a viewer" do
      it "is denied creating a note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        viewer = membership_with("viewer")
          sign_in(viewer)
        expect {
          post notes_path, params: { note: note_params_for(room_in_unit) }
        }.not_to change(ActivityLog, :count)

        expect(response).to redirect_to(find_a_room_path)
      end
    end
  end

  # Finding 1 regression (Phase 5 Task 7 review): the only a11y/rendering
  # sweep that visits a room's notes section (spec/system/rooms/show_spec.rb)
  # runs as a plain (non-authoring) user, so it never renders the create-note
  # form and never caught the duplicate DOM id below. notes/_list.html.erb
  # wraps "notes/form" in a `<div id="#{dom_id(notable, :new_note)}">`; the
  # form partial used to ALSO carry that same id on its own `<form>` tag
  # (invalid HTML — two elements sharing one id), and NotesController's reset
  # stream used to `replace` that id, which a browser's `getElementById`
  # resolves to the FIRST (outer) element — dropping the div's `mt-3`
  # spacing after the first successful submit. Both are fixed: the id lives
  # on the div only now, and the reset stream `update`s the div's inner
  # content instead of replacing the div itself.
  describe "GET /rooms/:id/edit (inline authoring form ids)" do
    it "renders the create-note form's DOM id exactly once" do
      workspace = stub_shared_workspace("notes-spec-workspace")
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      other_unit = create(:unit, workspace: workspace)
      room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
      room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
      editor = editor_for(unit)
        sign_in(editor)
      get edit_room_path(room_in_unit)

      expect(response).to have_http_status(:ok)

      new_note_id = ActionView::RecordIdentifier.dom_id(room_in_unit, :new_note)
      expect(response.body.scan(%r{id="#{new_note_id}"}).size).to eq(1)
    end

    it "resets the create form via turbo_stream.update (not .replace), so the wrapper survives for a second submit" do
      workspace = stub_shared_workspace("notes-spec-workspace")
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      other_unit = create(:unit, workspace: workspace)
      room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
      room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
      editor = editor_for(unit)
        sign_in(editor)
      new_note_id = ActionView::RecordIdentifier.dom_id(room_in_unit, :new_note)

      post notes_path, params: { note: note_params_for(room_in_unit) }, as: :turbo_stream
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(%(action="update" target="#{new_note_id}"))
      expect(response.body).not_to include(%(action="replace" target="#{new_note_id}"))

      # A second submit against the exact same target must still succeed:
      # if the first reset had `replace`d the wrapper div (consuming its
      # id), a real browser's next reset stream would have nothing left to
      # target. Two-for-two proves the wrapper (and its id) survives.
      expect {
        post notes_path, params: { note: note_params_for(room_in_unit) }, as: :turbo_stream
      }.to change(Note, :count).by(1)
      expect(response).to have_http_status(:ok)
      expect(response.body).to include(%(action="update" target="#{new_note_id}"))
    end

    # Whole-branch review I-1 (WCAG 2.2 AAA): notes/_form.html.erb renders
    # via `form_with model: record`, which derives its field ids from
    # `record.model_name.param_key` — "note" for a Note whether new OR
    # persisted. With one existing root note, an authoring editor's room
    # page renders THREE note forms (top create, that note's inline edit,
    # that note's reply) that, pre-fix, all emit the SAME body-field id
    # (`note_body`), so every `form.label :body` resolves to the FIRST
    # `#note_body` in document order (WCAG 1.3.1/3.3.2/4.1.2 failures at
    # AAA). This spec fails pre-fix (all 3 ids collapse to 1 unique value)
    # and passes once each context's field id is made unique.
    it "gives the create, edit, and reply forms distinct Lexxy body-field ids (I-1)" do
      workspace = stub_shared_workspace("notes-spec-workspace")
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      other_unit = create(:unit, workspace: workspace)
      room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
      room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
      editor = editor_for(unit)
        sign_in(editor)
      create(:note, notable: room_in_unit, workspace: workspace)

      get edit_room_path(room_in_unit)

      expect(response).to have_http_status(:ok)

      body_field_ids = response.body.scan(/id="([^"]*note_body)"/).flatten
      # Sanity: the create form + the existing note's edit form + its reply
      # form all render for an authoring editor with one root note present.
      expect(body_field_ids.size).to eq(3)
      expect(body_field_ids.uniq.size).to eq(body_field_ids.size)
    end
  end

  describe "PATCH /notes/:id" do
    context "as an admin" do
      it "updates the note, audits note.updated, and responds with a toast only (no note markup)" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        admin = membership_with("admin")
          sign_in(admin)
        expect {
          patch note_path(note), params: { note: { body: "Updated by admin" } }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1)

        log = ActivityLog.last
        expect(log.action).to eq("note.updated")
        expect(log.trackable).to eq(note)
        expect(note.reload.body.to_plain_text).to eq("Updated by admin")

        # No double-insert: the update broadcast (not this response) replaces
        # the note in place — the HTTP response body carries no note markup.
        expect(response.body).not_to include("Updated by admin")
      end

      it "re-renders the edit form in place with the body error when the update is invalid" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        admin = membership_with("admin")
          sign_in(admin)
        expect {
          patch note_path(note), params: { note: { body: "" } }, as: :turbo_stream
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_content)
        expect(response.body).to include(%(target="#{dom_id(note, :edit)}"))
        expect(response.body).to include(%(id="#{dom_id(note)}_note_body-error"))
        expect(note.reload.body.to_plain_text).not_to be_empty
      end
    end

    context "as the room's assigned-unit editor" do
      it "updates the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        editor = editor_for(unit)
          sign_in(editor)
        expect {
          patch note_path(note), params: { note: { body: "Updated by editor" } }, as: :turbo_stream
        }.to change(ActivityLog, :count).by(1)

        expect(ActivityLog.last.action).to eq("note.updated")
        expect(note.reload.body.to_plain_text).to eq("Updated by editor")
      end
    end

    context "as the other unit's editor" do
      it "is denied updating the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        other_editor = editor_for(other_unit)
          sign_in(other_editor)
        expect {
          patch note_path(note), params: { note: { body: "Hijacked" } }
        }.not_to change(ActivityLog, :count)

        expect(note.reload.body.to_plain_text).not_to eq("Hijacked")
        expect(response).to redirect_to(find_a_room_path)
      end
    end

    context "as a viewer" do
      it "is denied updating the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        viewer = membership_with("viewer")
          sign_in(viewer)
        expect {
          patch note_path(note), params: { note: { body: "Hijacked" } }
        }.not_to change(ActivityLog, :count)

        expect(response).to redirect_to(find_a_room_path)
      end
    end
  end

  describe "DELETE /notes/:id" do
    context "as an admin" do
      it "destroys the note via the block form, cascading to its replies, with exactly one ActivityLog" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        admin = membership_with("admin")
          sign_in(admin)
        reply = create(:note, notable: room_in_unit, workspace: workspace, parent: note)

        expect {
          delete note_path(note), as: :turbo_stream
        }.to change(ActivityLog, :count).by(1).and change(Note, :count).by(-2)

        log = ActivityLog.last
        expect(log.action).to eq("note.destroyed")
        expect(log.before_after["after"]).to be_nil
        expect { reply.reload }.to raise_error(ActiveRecord::RecordNotFound)

        expect(response.body).not_to include(note.body.to_plain_text)
      end
    end

    context "as the room's assigned-unit editor" do
      it "destroys the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        editor = editor_for(unit)
          sign_in(editor)
        expect {
          delete note_path(note), as: :turbo_stream
        }.to change(ActivityLog, :count).by(1).and change(Note, :count).by(-1)

        expect(ActivityLog.last.action).to eq("note.destroyed")
      end
    end

    context "as the other unit's editor" do
      it "is denied destroying the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        other_editor = editor_for(other_unit)
          sign_in(other_editor)
        expect {
          delete note_path(note)
        }.not_to change(Note, :count)

        expect(response).to redirect_to(find_a_room_path)
      end
    end

    context "as a viewer" do
      it "is denied destroying the note" do
        workspace = stub_shared_workspace("notes-spec-workspace")
        building = create(:building, workspace: workspace)
        unit = create(:unit, workspace: workspace)
        other_unit = create(:unit, workspace: workspace)
        room_in_unit = create(:room, building: building, workspace: workspace, unit: unit)
        room_other_unit = create(:room, building: building, workspace: workspace, unit: other_unit)
        note = create(:note, notable: room_in_unit, workspace: workspace)
        viewer = membership_with("viewer")
          sign_in(viewer)
        expect {
          delete note_path(note)
        }.not_to change(Note, :count)

        expect(response).to redirect_to(find_a_room_path)
      end
    end
  end
end
