require "rails_helper"

# Admin CRUD for the three fixed announcement slots; mutations go through Curation::Apply.
RSpec.describe "Admin announcements", type: :request do
  describe "GET /admin/announcements" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, admin_announcements_path)
      end
    end

    it "returns 200 for an admin, listing all three slots' filled/empty state" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      sign_in(membership_with("admin"))

      get admin_announcements_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("announcements.slots.home_page"))
      expect(response.body).to include(I18n.t("announcements.slots.find_a_room_page"))
      expect(response.body).to include(I18n.t("announcements.slots.about_page"))
    end
  end

  describe "GET /admin/announcements/new" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, new_admin_announcement_path)
      end
    end

    it "offers only the unfilled slots for an admin (home_page is already filled)" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      sign_in(membership_with("admin"))

      get new_admin_announcement_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include(I18n.t("announcements.slots.find_a_room_page"))
      expect(response.body).to include(I18n.t("announcements.slots.about_page"))
      expect(response.body).not_to include(
        "value=\"home_page\"" # the already-filled slot is never an option in the picker
      )
    end

    # With nothing left to pick, the form would render an empty slot picker
    # and any submission would fail validation — so `new` turns around at the
    # door and says why. Asserting the message, not just the redirect: the
    # redirect target is the same one a successful create uses, so only the
    # flash distinguishes "created" from "there was nothing to create".
    it "redirects an admin away with an explanation when all three slots are already filled" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      create(:announcement, workspace: workspace, slot: "find_a_room_page", body: "Find")
      create(:announcement, workspace: workspace, slot: "about_page", body: "About")
      sign_in(membership_with("admin"))

      get new_admin_announcement_path

      expect(response).to redirect_to(admin_announcements_path)
      expect(flash[:alert]).to eq(I18n.t("admin.announcements.new.no_unfilled_slots"))
    end
  end

  describe "POST /admin/announcements" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :post, admin_announcements_path, { announcement: { slot: "about_page", body: "About us" } })
      end
    end

    describe "as an admin" do
      it "fills an unfilled slot and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
          sign_in(membership_with("admin"))
        expect {
          post admin_announcements_path, params: { announcement: { slot: "about_page", body: "About us" } }
        }.to change(Announcement, :count).by(1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_announcements_path)

        created = Announcement.for(:about_page)
        expect(created.body.to_plain_text).to eq("About us")

        log = ActivityLog.last
        expect(log.action).to eq("announcement.created")
        expect(log.trackable).to eq(created)
        expect(log.before_after).to be_present
      end

      it "rejects a duplicate-slot create with 422, no new record, and no ActivityLog" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
          sign_in(membership_with("admin"))
        expect {
          post admin_announcements_path, params: { announcement: { slot: "home_page", body: "Duplicate" } }
        }.not_to change(Announcement, :count)
        expect {
          post admin_announcements_path, params: { announcement: { slot: "home_page", body: "Duplicate" } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end

      # Assigning an out-of-enum value to a Rails `enum` raises ArgumentError
      # at ASSIGNMENT time — before Curation::Apply's own rescue
      # (ActiveRecord::RecordInvalid/RecordNotDestroyed) ever sees it — so a
      # crafted slot must be caught by the controller before it ever reaches
      # the enum setter, or this would 500 instead of 422.
      it "rejects a crafted invalid slot with 422 (not 500), no new record, and no ActivityLog" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
          sign_in(membership_with("admin"))
        expect {
          post admin_announcements_path, params: { announcement: { slot: "not_a_slot", body: "Crafted" } }
        }.not_to change(Announcement, :count)
        expect {
          post admin_announcements_path, params: { announcement: { slot: "not_a_slot", body: "Crafted" } }
        }.not_to change(ActivityLog, :count)

        expect(response).to have_http_status(:unprocessable_entity)
      end
    end
  end

  describe "GET /admin/announcements/:id/edit" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :get, edit_admin_announcement_path(announcement))
      end
    end

    it "returns 200 for an admin" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      sign_in(membership_with("admin"))

      get edit_admin_announcement_path(announcement)

      expect(response).to have_http_status(:ok)
    end
  end

  describe "PATCH /admin/announcements/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :patch, admin_announcement_path(announcement), { announcement: { body: "Denied edit" } })
      end
    end

    describe "as an admin" do
      it "edits the body and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
          sign_in(membership_with("admin"))
        expect {
          patch admin_announcement_path(announcement), params: { announcement: { body: "Updated welcome" } }
        }.to change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_announcements_path)
        expect(announcement.reload.body.to_plain_text).to eq("Updated welcome")

        log = ActivityLog.last
        expect(log.action).to eq("announcement.updated")
        expect(log.trackable).to eq(announcement)
        expect(log.before_after).to be_present
      end
    end
  end

  describe "DELETE /admin/announcements/:id" do
    %i[viewer editor].each do |role|
      it "denies a non-admin with the standard not-authorized redirect + alert" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
        actor = role == :editor ? editor_actor : membership_with("viewer")
        expect_admin_only_denial(actor, :delete, admin_announcement_path(announcement))
      end
    end

    describe "as an admin" do
      it "destroys the announcement and writes exactly one audited ActivityLog row" do
        workspace = stub_shared_workspace("announcements-spec-workspace")
        announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
          sign_in(membership_with("admin"))
        expect {
          delete admin_announcement_path(announcement)
        }.to change(Announcement, :count).by(-1)
          .and change(ActivityLog, :count).by(1)

        expect(response).to redirect_to(admin_announcements_path)
        expect(Announcement.for(:home_page)).to be_nil

        log = ActivityLog.last
        expect(log.action).to eq("announcement.destroyed")
        expect(log.before_after["after"]).to be_nil
      end
    end
  end

  # Brief §14.1 (optional): the shared banner partial no-ops on nil and
  # renders when the slot is filled — proven here on the home page since
  # `let!(:announcement)` above is the home_page slot.
  describe "the home page banner" do
    it "renders the home_page announcement's body" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      get root_path

      expect(response.body).to include("Welcome")
      expect(response.body).to include(I18n.t("announcements.banner.aria_label"))
    end

    it "renders nothing when no home_page announcement exists" do
      workspace = stub_shared_workspace("announcements-spec-workspace")
      announcement = create(:announcement, workspace: workspace, slot: "home_page", body: "Welcome")
      announcement.destroy!

      get root_path

      expect(response.body).not_to include(I18n.t("announcements.banner.aria_label"))
    end
  end
end
