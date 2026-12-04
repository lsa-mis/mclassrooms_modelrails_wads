require "rails_helper"

# Hiding and unhiding a building; admin-only.
RSpec.describe "Building visibility (hide/unhide)", type: :request do
  describe "POST /buildings/:building_id/hiding as an admin" do
    it "hides the building, stays on the building page, and audits the change" do
      workspace = stub_shared_workspace("building-visibility-spec-workspace")
      building = create(:building, workspace: workspace)
      classroom = create(:room, building: building, workspace: workspace)
      admin = membership_with("admin")
        sign_in(admin)
      expect {
        post building_hiding_path(building)
      }.to change(ActivityLog, :count).by(1)

      expect(response).to redirect_to(building_path(building))
      expect(flash[:notice]).to eq(I18n.t("buildings.hide.success"))

      building.reload
      expect(building).to be_hidden
      expect(building.hidden_by).to eq(admin)

      log = ActivityLog.last
      expect(log.action).to eq("building.hidden")
      expect(log.before_after["before"]).to eq("hidden_at" => nil, "hidden_by_id" => nil)
      expect(log.before_after["after"]["hidden_by_id"]).to eq(admin.id)
      expect(log.before_after["after"]["hidden_at"]).to be_present
    end
  end

  describe "DELETE /buildings/:building_id/hiding as an admin" do
    it "unhides the building, redirects to the building, and audits the change" do
      workspace = stub_shared_workspace("building-visibility-spec-workspace")
      building = create(:building, workspace: workspace)
      classroom = create(:room, building: building, workspace: workspace)
      admin = membership_with("admin")
      sign_in(admin)
      building.update!(hidden_at: Time.current, hidden_by: admin)
      expect {
        delete building_hiding_path(building)
      }.to change(ActivityLog, :count).by(1)

      expect(response).to redirect_to(building_path(building))
      expect(flash[:notice]).to eq(I18n.t("buildings.unhide.success"))

      building.reload
      expect(building).not_to be_hidden
      expect(building.hidden_by).to be_nil

      log = ActivityLog.last
      expect(log.action).to eq("building.unhidden")
      expect(log.before_after["before"]["hidden_by_id"]).to eq(admin.id)
      expect(log.before_after["after"]).to eq("hidden_at" => nil, "hidden_by_id" => nil)
    end
  end

  describe "as a non-admin viewer" do
    it "denies a non-admin with the standard not-authorized redirect + alert" do
      workspace = stub_shared_workspace("building-visibility-spec-workspace")
      building = create(:building, workspace: workspace)
      classroom = create(:room, building: building, workspace: workspace)
      actor = membership_with("viewer")
      expect_admin_only_denial(actor, :post, building_hiding_path(building))
    end

    it "denies unhide too, and writes no ActivityLog" do
      workspace = stub_shared_workspace("building-visibility-spec-workspace")
      building = create(:building, workspace: workspace)
      classroom = create(:room, building: building, workspace: workspace)
      viewer = membership_with("viewer")
      building.update!(hidden_at: Time.current)
      sign_in(viewer)

      expect {
        delete building_hiding_path(building)
      }.not_to change(ActivityLog, :count)

      expect(response).to redirect_to(find_a_room_path)
      expect(flash[:alert]).to eq(I18n.t("errors.not_authorized"))
      expect(building.reload).to be_hidden
    end
  end
end
