require "rails_helper"

# Admin CRUD for characteristic display rules; admin-only end to end.
RSpec.describe "Admin characteristic display rules", type: :request do
  # CodeNormalizer downcases and strips every non-alphanumeric character, so
  # what goes in as "PHYSLAB" is stored — and rendered — as "physlab". Chosen
  # to be distinctive: asserting on a short code that collides with an
  # icon_key ("wifi") would pass on the wrong substring.
  describe "GET /admin/characteristic_display_rules" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, admin_characteristic_display_rules_path)
      end
    end

    it "returns 200 for an admin, listing the workspace's rules" do
      workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
      rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
      sign_in(membership_with("admin"))

      get admin_characteristic_display_rules_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("physlab")
    end

    # for_current_workspace (CLAUDE.md deviation #1) is what keeps another
    # workspace's overrides off this page — there is no default_scope doing it
    # ambiently, so the scope has to be proven.
    it "does not list a rule belonging to another workspace" do
      workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
      rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
      foreign = create(:characteristic_display_rule, short_code: "FOREIGNCODE")
      sign_in(membership_with("admin"))

      get admin_characteristic_display_rules_path

      expect(response.body).not_to include(foreign.short_code)
    end
  end

  describe "GET /admin/characteristic_display_rules/new" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, new_admin_characteristic_display_rule_path)
      end
    end

    it "returns 200 for an admin" do
      workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
      rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
      sign_in(membership_with("admin"))

      get new_admin_characteristic_display_rule_path

      expect(response).to have_http_status(:ok)
    end
  end

  describe "POST /admin/characteristic_display_rules" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        valid_params = { characteristic_display_rule: { short_code: "PROJ", icon_key: "projector",
                                         category_override: "Technology", filterable: "1", team_learning: "0" } }
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :post, admin_characteristic_display_rules_path, valid_params)
      end
    end

    describe "as an admin" do
      it "creates the rule, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
        valid_params = { characteristic_display_rule: { short_code: "PROJ", icon_key: "projector",
                                         category_override: "Technology", filterable: "1", team_learning: "0" } }
          sign_in(membership_with("admin"))
        expect {
          post admin_characteristic_display_rules_path, params: valid_params
        }.to change(CharacteristicDisplayRule, :count).by(1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_characteristic_display_rules_path)
        expect(flash[:notice]).to eq(I18n.t("admin.characteristic_display_rules.create.success"))

        # Scoped by `workspace:` explicitly rather than for_current_workspace:
        # Current.workspace is per-request and is already reset by the time
        # this runs, so the named scope would match workspace_id IS NULL.
        created = CharacteristicDisplayRule.find_by!(workspace: workspace, short_code: "proj")
        expect(created.icon_key).to eq("projector")

        log = ActivityLog.last
        expect(log.action).to eq("characteristic_display_rule.created")
        expect(log.trackable).to eq(created)
        expect(log.before_after).to be_present
      end

      it "rejects a duplicate short_code with 422, no new record, and no ActivityLog" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
          sign_in(membership_with("admin"))
        duplicate = { characteristic_display_rule: { short_code: rule.short_code, icon_key: "wifi" } }

        expect {
          post admin_characteristic_display_rules_path, params: duplicate
        }.not_to change(CharacteristicDisplayRule, :count)
        expect {
          post admin_characteristic_display_rules_path, params: duplicate
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  describe "GET /admin/characteristic_display_rules/:id/edit" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, edit_admin_characteristic_display_rule_path(rule))
      end
    end

    it "returns 200 for an admin" do
      workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
      rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
      sign_in(membership_with("admin"))

      get edit_admin_characteristic_display_rule_path(rule)

      expect(response).to have_http_status(:ok)
    end

    # set_characteristic_display_rule resolves through for_current_workspace,
    # so a foreign id raises RecordNotFound rather than yielding someone
    # else's record. ApplicationController#record_not_found turns that into a
    # redirect + generic alert for an HTML request (a 404 status only for
    # turbo_stream/json), so the admin learns nothing about whether that id
    # exists in some other workspace.
    it "refuses a rule belonging to another workspace, disclosing nothing" do
      workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
      rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
      foreign = create(:characteristic_display_rule, short_code: "FOREIGNCODE")
      sign_in(membership_with("admin"))

      get edit_admin_characteristic_display_rule_path(foreign)

      expect(response).to redirect_to(root_path)
      expect(flash[:alert]).to eq(I18n.t("errors.not_found"))
      expect(response.body).not_to include(foreign.short_code)
    end
  end

  describe "PATCH /admin/characteristic_display_rules/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :patch, admin_characteristic_display_rule_path(rule), { characteristic_display_rule: { icon_key: "denied" } })
      end
    end

    describe "as an admin" do
      it "updates the rule, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
          sign_in(membership_with("admin"))
        expect {
          patch admin_characteristic_display_rule_path(rule),
            params: { characteristic_display_rule: { icon_key: "projector" } }
        }.to change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_characteristic_display_rules_path)
        expect(flash[:notice]).to eq(I18n.t("admin.characteristic_display_rules.update.success"))
        expect(rule.reload.icon_key).to eq("projector")

        log = ActivityLog.last
        expect(log.action).to eq("characteristic_display_rule.updated")
        expect(log.trackable).to eq(rule)
        expect(log.before_after).to be_present
      end

      it "rejects a blank short_code with 422 and leaves the record alone" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
          sign_in(membership_with("admin"))
        expect {
          patch admin_characteristic_display_rule_path(rule),
            params: { characteristic_display_rule: { short_code: "" } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
        expect(rule.reload.short_code).to eq("physlab")
      end
    end
  end

  describe "DELETE /admin/characteristic_display_rules/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :delete, admin_characteristic_display_rule_path(rule))
      end
    end

    describe "as an admin" do
      it "deletes the rule, says so, and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("characteristic-rules-spec-workspace")
        rule = create(:characteristic_display_rule, workspace: workspace, short_code: "PHYSLAB", icon_key: "wifi")
          sign_in(membership_with("admin"))
        expect {
          delete admin_characteristic_display_rule_path(rule)
        }.to change(CharacteristicDisplayRule, :count).by(-1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_characteristic_display_rules_path)
        expect(flash[:notice]).to eq(I18n.t("admin.characteristic_display_rules.destroy.success"))

        log = ActivityLog.last
        expect(log.action).to eq("characteristic_display_rule.destroyed")
        expect(log.before_after["after"]).to be_nil
      end
    end
  end
end
