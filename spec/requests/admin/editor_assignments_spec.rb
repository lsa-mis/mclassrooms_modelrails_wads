require "rails_helper"

# Admin grant/revoke of unit editor claims; admin-only, no editor carve-out.
RSpec.describe "Admin editor assignments", type: :request do
  # A genuinely cross-tenant user: their only kept membership is in a
  # DIFFERENT workspace, never `workspace`. Built by temporarily repointing
  # the shared-workspace stub during onboarding — User#onboard_workspace,
  # under :shared, auto-joins whatever TenancyConfig.shared_workspace_slug
  # resolves to at creation time (app/lib/tenancy_config.rb reads the stub
  # fresh on every call, no memoization) — then restoring it before the
  # actual request under test runs.
  def foreign_user(workspace)
    other = create(:workspace, slug: "editor-assignments-other-workspace", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(other.slug)
    user = create(:user)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    user
  end

  describe "GET /admin/editor_assignments" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, admin_editor_assignments_path)
      end
    end

    it "returns 200 for an admin, grouping granted assignments by unit" do
      workspace = stub_shared_workspace("editor-assignments-spec-workspace")
      unit = create(:unit, workspace: workspace)
      member = membership_with("viewer")
      sign_in(membership_with("admin"))
      create(:editor_assignment, user: member, unit: unit, workspace: workspace)

      get admin_editor_assignments_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(unit.display_name)
      # HTML-escaped: Faker names can carry an apostrophe ("O'Hara" renders
      # as O&#39;Hara), which made this assertion seed-dependent.
      expect(response.body).to include(ERB::Util.html_escape(member.full_name))
    end
  end

  describe "GET /admin/editor_assignments/new" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, new_admin_editor_assignment_path)
      end
    end

    it "returns 200 for an admin, offering the kept member and the unit as choices" do
      workspace = stub_shared_workspace("editor-assignments-spec-workspace")
      unit = create(:unit, workspace: workspace)
      member = membership_with("viewer")
      sign_in(membership_with("admin"))
      unit # force creation
      member # force creation

      get new_admin_editor_assignment_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(unit.display_name)
      # HTML-escaped: Faker names can carry an apostrophe ("O'Hara" renders
      # as O&#39;Hara), which made this assertion seed-dependent.
      expect(response.body).to include(ERB::Util.html_escape(member.full_name))
    end
  end

  describe "POST /admin/editor_assignments" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        member = membership_with("viewer")
        unit = create(:unit, workspace: workspace)
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :post, admin_editor_assignments_path, { editor_assignment: { user_id: member.id, unit_id: unit.id } })
      end
    end

    describe "as an admin" do
      it "grants a (user, unit) pair and writes exactly one audited editor_assignment.granted ActivityLog row" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
        member = membership_with("viewer")
          sign_in(membership_with("admin"))
        member_id = member.id # force creation before the block below (Membership is Trackable)
        unit_id = unit.id # force creation before the block below

        expect {
          post admin_editor_assignments_path, params: { editor_assignment: { user_id: member_id, unit_id: unit_id } }
        }.to change(EditorAssignment, :count).by(1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_editor_assignments_path)
        expect(flash[:notice]).to eq(I18n.t("admin.editor_assignments.create.success"))

        created = EditorAssignment.last
        expect(created.user).to eq(member)
        expect(created.unit).to eq(unit)

        log = ActivityLog.last
        expect(log.action).to eq("editor_assignment.granted")
        expect(log.trackable).to eq(created)
        expect(log.before_after).to be_present
      end

      it "rejects a duplicate (user, unit) pair with 422, no new record, and no ActivityLog" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
        member = membership_with("viewer")
          sign_in(membership_with("admin"))
        create(:editor_assignment, user: member, unit: unit, workspace: workspace)

        expect {
          post admin_editor_assignments_path, params: { editor_assignment: { user_id: member.id, unit_id: unit.id } }
        }.not_to change(EditorAssignment, :count)
        expect {
          post admin_editor_assignments_path, params: { editor_assignment: { user_id: member.id, unit_id: unit.id } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end

      it "rejects a create naming a unit outside the current workspace, without granting it" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        member = membership_with("viewer")
          sign_in(membership_with("admin"))
        foreign_unit = create(:unit) # its own throwaway workspace, never `workspace`

        expect {
          post admin_editor_assignments_path,
            params: { editor_assignment: { user_id: member.id, unit_id: foreign_unit.id } }
        }.not_to change(EditorAssignment, :count)

        expect {
          post admin_editor_assignments_path,
            params: { editor_assignment: { user_id: member.id, unit_id: foreign_unit.id } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(EditorAssignment.where(unit_id: foreign_unit.id)).not_to exist
      end

      it "rejects a create naming a user outside the current workspace, without granting it" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
          sign_in(membership_with("admin"))
        outsider = foreign_user(workspace)

        expect {
          post admin_editor_assignments_path,
            params: { editor_assignment: { user_id: outsider.id, unit_id: unit.id } }
        }.not_to change(EditorAssignment, :count)

        expect {
          post admin_editor_assignments_path,
            params: { editor_assignment: { user_id: outsider.id, unit_id: unit.id } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(EditorAssignment.where(user_id: outsider.id)).not_to exist
      end
    end
  end

  describe "DELETE /admin/editor_assignments/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
        member = membership_with("viewer")
        assignment = create(:editor_assignment, user: member, unit: unit, workspace: workspace)
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :delete, admin_editor_assignment_path(assignment))
      end
    end

    describe "as an admin" do
      it "revokes the assignment and writes exactly one audited editor_assignment.revoked ActivityLog row" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
        member = membership_with("viewer")
        assignment = create(:editor_assignment, user: member, unit: unit, workspace: workspace)
          sign_in(membership_with("admin"))
        expect {
          delete admin_editor_assignment_path(assignment)
        }.to change(EditorAssignment, :count).by(-1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_editor_assignments_path)
        expect(flash[:notice]).to eq(I18n.t("admin.editor_assignments.destroy.success"))

        log = ActivityLog.last
        expect(log.action).to eq("editor_assignment.revoked")
        expect(log.before_after["after"]).to be_nil
      end

      # RoleResolver.for is DB-backed on EVERY call (app/lib/role_resolver.rb,
      # no session caching) — so a revoke's effect is immediate: the very
      # next RoleResolver.for(user) call resolves editor? false and
      # editor_unit_ids no longer includes the revoked unit, with no cache to
      # bust.
      it "takes immediate effect: the revoked user's editor? resolves false right after, no session caching" do
        workspace = stub_shared_workspace("editor-assignments-spec-workspace")
        unit = create(:unit, workspace: workspace)
        member = membership_with("viewer")
        assignment = create(:editor_assignment, user: member, unit: unit, workspace: workspace)
          sign_in(membership_with("admin"))
        expect(RoleResolver.for(member).editor?).to be true
        expect(RoleResolver.for(member).editor_unit_ids).to include(unit.id)

        delete admin_editor_assignment_path(assignment)

        expect(RoleResolver.for(member).editor?).to be false
        expect(RoleResolver.for(member).editor_unit_ids).not_to include(unit.id)
      end
    end
  end
end
