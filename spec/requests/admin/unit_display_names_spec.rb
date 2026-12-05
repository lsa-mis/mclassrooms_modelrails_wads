require "rails_helper"

# Admin CRUD for unit display names; admin-only end to end.
RSpec.describe "Admin unit display names", type: :request do
  describe "GET /admin/unit_display_names" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, admin_unit_display_names_path)
      end
    end

    it "returns 200 for an admin, listing the workspace's overrides" do
      workspace = stub_shared_workspace("unit-display-names-spec-workspace")
      display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
      sign_in(membership_with("admin"))

      get admin_unit_display_names_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Department of Physics")
    end

    # for_current_workspace (CLAUDE.md deviation #1) is what keeps another
    # workspace's overrides off this page — no default_scope does it ambiently.
    it "does not list an override belonging to another workspace" do
      workspace = stub_shared_workspace("unit-display-names-spec-workspace")
      display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
      foreign = create(:unit_display_name, display_name: "Foreign Faculty Of Elsewhere")
      sign_in(membership_with("admin"))

      get admin_unit_display_names_path

      expect(response.body).not_to include(foreign.display_name)
    end
  end

  describe "GET /admin/unit_display_names/new" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, new_admin_unit_display_name_path)
      end
    end

    it "returns 200 for an admin" do
      workspace = stub_shared_workspace("unit-display-names-spec-workspace")
      display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
      sign_in(membership_with("admin"))

      get new_admin_unit_display_name_path

      expect(response).to have_http_status(:ok)
    end
  end

  describe "POST /admin/unit_display_names" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        valid_params = { unit_display_name: { department_group: "LSACHEM", display_name: "Department of Chemistry" } }
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :post, admin_unit_display_names_path, valid_params)
      end
    end

    describe "as an admin" do
      it "creates the override, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
        valid_params = { unit_display_name: { department_group: "LSACHEM", display_name: "Department of Chemistry" } }
          sign_in(membership_with("admin"))
        expect {
          post admin_unit_display_names_path, params: valid_params
        }.to change(UnitDisplayName, :count).by(1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_unit_display_names_path)
        expect(flash[:notice]).to eq(I18n.t("admin.unit_display_names.create.success"))

        # Scoped by `workspace:` explicitly rather than for_current_workspace:
        # Current.workspace is per-request and is already reset by the time
        # this runs, so the named scope would match workspace_id IS NULL.
        created = UnitDisplayName.find_by!(workspace: workspace, department_group: "LSACHEM")
        expect(created.display_name).to eq("Department of Chemistry")

        log = ActivityLog.last
        expect(log.action).to eq("unit_display_name.created")
        expect(log.trackable).to eq(created)
        expect(log.before_after).to be_present
      end

      it "rejects a duplicate department_group with 422, no new record, and no ActivityLog" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
          sign_in(membership_with("admin"))
        duplicate = { unit_display_name: { department_group: display_name.department_group,
                                           display_name: "Physics, again" } }

        expect {
          post admin_unit_display_names_path, params: duplicate
        }.not_to change(UnitDisplayName, :count)
        expect {
          post admin_unit_display_names_path, params: duplicate
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end

      it "rejects a blank display_name with 422 and no new record" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
          sign_in(membership_with("admin"))
        expect {
          post admin_unit_display_names_path,
            params: { unit_display_name: { department_group: "LSAMATH", display_name: "" } }
        }.not_to change(UnitDisplayName, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  describe "GET /admin/unit_display_names/:id/edit" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, edit_admin_unit_display_name_path(display_name))
      end
    end

    it "returns 200 for an admin" do
      workspace = stub_shared_workspace("unit-display-names-spec-workspace")
      display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
      sign_in(membership_with("admin"))

      get edit_admin_unit_display_name_path(display_name)

      expect(response).to have_http_status(:ok)
    end

    # set_unit_display_name resolves through for_current_workspace, so a
    # foreign id raises RecordNotFound rather than yielding someone else's
    # record. ApplicationController#record_not_found turns that into a
    # redirect + generic alert for an HTML request (a 404 status only for
    # turbo_stream/json), so the admin learns nothing about whether that id
    # exists in some other workspace.
    it "refuses an override belonging to another workspace, disclosing nothing" do
      workspace = stub_shared_workspace("unit-display-names-spec-workspace")
      display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
      foreign = create(:unit_display_name, display_name: "Foreign Faculty Of Elsewhere")
      sign_in(membership_with("admin"))

      get edit_admin_unit_display_name_path(foreign)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("errors.not_found"))
      expect(response.body).not_to include(foreign.display_name)
    end
  end

  describe "PATCH /admin/unit_display_names/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :patch, admin_unit_display_name_path(display_name), { unit_display_name: { display_name: "Denied edit" } })
      end
    end

    describe "as an admin" do
      it "updates the override, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
          sign_in(membership_with("admin"))
        expect {
          patch admin_unit_display_name_path(display_name),
            params: { unit_display_name: { display_name: "Physics & Astronomy" } }
        }.to change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_unit_display_names_path)
        expect(flash[:notice]).to eq(I18n.t("admin.unit_display_names.update.success"))
        expect(display_name.reload.display_name).to eq("Physics & Astronomy")

        log = ActivityLog.last
        expect(log.action).to eq("unit_display_name.updated")
        expect(log.trackable).to eq(display_name)
        expect(log.before_after).to be_present
      end

      it "rejects a blank display_name with 422 and leaves the record alone" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
          sign_in(membership_with("admin"))
        expect {
          patch admin_unit_display_name_path(display_name), params: { unit_display_name: { display_name: "" } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(display_name.reload.display_name).to eq("Department of Physics")
      end
    end
  end

  describe "DELETE /admin/unit_display_names/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                 department_group: "LSAPHYS", display_name: "Department of Physics")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :delete, admin_unit_display_name_path(display_name))
      end
    end

    describe "as an admin" do
      it "deletes the override, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("unit-display-names-spec-workspace")
        display_name = create(:unit_display_name, workspace: workspace,
                                   department_group: "LSAPHYS", display_name: "Department of Physics")
          sign_in(membership_with("admin"))
        expect {
          delete admin_unit_display_name_path(display_name)
        }.to change(UnitDisplayName, :count).by(-1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_unit_display_names_path)
        expect(flash[:notice]).to eq(I18n.t("admin.unit_display_names.destroy.success"))

        log = ActivityLog.last
        expect(log.action).to eq("unit_display_name.destroyed")
        expect(log.before_after["after"]).to be_nil
      end
    end
  end
end
