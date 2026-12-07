require "rails_helper"

RSpec.describe "Room media as nested resources", type: :request do
  describe "routing" do
    def route(method, path) = Rails.application.routes.recognize_path(path, method: method)

    it "draws only resourceful routes for a room's media and floor plan" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      expect(route(:delete, "/rooms/123/panorama")).to include(controller: "rooms/panoramas", action: "destroy", room_id: "123")
      expect(route(:patch, "/rooms/123/panorama")).to include(controller: "rooms/panoramas", action: "update", room_id: "123")
      expect(route(:patch, "/rooms/123/seating_chart")).to include(controller: "rooms/seating_charts", action: "update")
      expect(route(:patch, "/rooms/123/gallery")).to include(controller: "rooms/galleries", action: "update")
      expect(route(:delete, "/rooms/123/seating_chart")).to include(controller: "rooms/seating_charts", action: "destroy")
      expect(route(:delete, "/rooms/123/photos/9")).to include(controller: "rooms/photos", action: "destroy", id: "9")
      expect(route(:get, "/buildings/123/floors/2")).to include(controller: "buildings/floors", action: "show")
      expect(Rails.application.routes.url_helpers).not_to respond_to(:floor_plan_room_path)
    end
  end

  describe "DELETE /rooms/:room_id/panorama" do
    it "removes the panorama for an admin, audits it, and reopens the panorama editor" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
        attach_panorama!(room)
      sign_in(admin)

      expect { delete room_panorama_path(room) }.to change(ActivityLog, :count).by(1)

      expect(room.reload.panorama).not_to be_attached
      expect(ActivityLog.last.action).to eq("room.media_updated")
      expect(response).to redirect_to(edit_room_path(room, open: "panorama"))
      expect(flash[:notice]).to eq(I18n.t("rooms.edit.panorama_removed"))
    end

    it "says why a removal failed inside the reopened editor, where the toast can't be heard" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
        attach_panorama!(room)
      allow(Curation::Apply).to receive(:call).and_return(Result.failure("The panorama is locked"))
      sign_in(admin)

      delete room_panorama_path(room)

      expect(flash[:alert]).to eq("The panorama is locked")
      follow_redirect!
      editor = page.find("[data-modal-open-value='true'] dialog#panorama-editor", visible: :all)
      expect(editor["aria-describedby"]).to be_present
      expect(page.find("##{editor['aria-describedby']}", visible: :all).text(:all)).to eq("The panorama is locked")
    end

    it "is refused for the room's unit editor and leaves the panorama" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
        attach_panorama!(room)
      sign_in(editor_for(unit))

      delete room_panorama_path(room)

      expect(response).to redirect_to(find_a_room_path)
      expect(room.reload.panorama).to be_attached
    end
  end

  describe "DELETE /rooms/:room_id/seating_chart" do
    it "removes the seating chart for an admin and reopens its editor" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
      room.seating_chart.attach(io: file_fixture("seating_chart.pdf").open, filename: "chart.pdf",
                                content_type: "application/pdf")
      sign_in(admin)

      delete room_seating_chart_path(room)

      expect(room.reload.seating_chart).not_to be_attached
      expect(response).to redirect_to(edit_room_path(room, open: "seating_chart"))
      expect(flash[:notice]).to eq(I18n.t("rooms.edit.seating_chart_removed"))
    end
  end

  describe "DELETE /rooms/:room_id/photos/:id" do
    it "removes the photo for an admin, audits it, and reopens the photos editor" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
      photo = create(:media_asset, owner: room, workspace: workspace, position: 1)
      sign_in(admin)

      expect { delete room_photo_path(room, photo) }.to change(ActivityLog, :count).by(1)

      expect(MediaAsset.exists?(photo.id)).to be(false)
      expect(response).to redirect_to(edit_room_path(room, open: "gallery"))
      expect(flash[:notice]).to eq(I18n.t("rooms.edit.photo_removed", position: 1))
    end

    it "names the removed photo by its row in the editor, not its stored position" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
      photo = create(:media_asset, owner: room, workspace: workspace, position: 1)
      tied = create(:media_asset, owner: room, workspace: workspace, position: 1)
      later = create(:media_asset, owner: room, workspace: workspace, position: 7)
      sign_in(admin)

      get edit_room_path(room)
      expect(page.find("button[form='photo-remove-#{tied.id}']", visible: :all).text(:all).squish).to end_with(" 2")

      delete room_photo_path(room, later)
      expect(flash[:notice]).to eq(I18n.t("rooms.edit.photo_removed", position: 3))

      delete room_photo_path(room, tied)
      expect(flash[:notice]).to eq(I18n.t("rooms.edit.photo_removed", position: 2))
    end

    it "never reaches another room's photo" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
      photo = create(:media_asset, owner: room, workspace: workspace, position: 1)
      other_room = create(:room, building: building, workspace: workspace)
      foreign = create(:media_asset, owner: other_room, workspace: workspace, position: 1)
      sign_in(admin)

      delete room_photo_path(room, foreign)

      expect(MediaAsset.exists?(foreign.id)).to be(true)
    end
  end

  describe "GET /rooms/:room_id/edit?open=…" do
    it "reopens whichever media editor it names" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
        sign_in(admin)
      attach_panorama!(room)

      get edit_room_path(room, open: "panorama")
      expect(page).to have_css("[data-modal-open-value='true'] dialog#panorama-editor", visible: :all)

      get edit_room_path(room, open: "seating_chart")
      expect(page).to have_css("[data-modal-open-value='true'] dialog#seating-chart-editor", visible: :all)
    end

    it "ignores a name it doesn't know" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
      admin = membership_with("admin")
        sign_in(admin)
      get edit_room_path(room, open: "everything")

      expect(page).to have_no_css("[data-modal-open-value='true'] dialog", visible: :all)
    end
  end

  describe "saving a media dialog as the room's unit editor" do
    it "is refused for the panorama, the seating chart and the photos, and writes nothing" do
      workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
      allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
      allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
      building = create(:building, workspace: workspace)
      unit = create(:unit, workspace: workspace)
      room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
        sign_in(editor_for(unit))
      expect {
        patch room_panorama_path(room), params: { room: { panorama_alt: "Hijacked" } }
        patch room_seating_chart_path(room), params: { room: { seating_chart_alt: "Hijacked" } }
        patch room_gallery_path(room), params: { room: { gallery_attributes: {
          "0" => { position: "1", image: fixture_file_upload("room.jpg", "image/jpeg") }
        } } }
      }.not_to change(ActivityLog, :count)

      expect(response).to redirect_to(find_a_room_path)
      expect(room.reload.panorama_alt).not_to eq("Hijacked")
      expect(room.seating_chart_alt).not_to eq("Hijacked")
      expect(room.gallery).to be_empty
    end
  end

  it "no longer routes removals through the room update" do
    workspace = create(:workspace, slug: "room-media-resources-spec", personal: false)
    allow(Rails.configuration.x.tenancy).to receive(:onboarding).and_return(:shared)
    allow(Rails.configuration.x.tenancy).to receive(:shared_workspace_slug).and_return(workspace.slug)
    building = create(:building, workspace: workspace)
    unit = create(:unit, workspace: workspace)
    room = create(:room, building: building, workspace: workspace, unit: unit, facility_code: "MAS1401")
    admin = membership_with("admin")
    attach_panorama!(room)
    sign_in(admin)

    patch room_path(room), params: { room: { remove_panorama: "1" } }

    expect(response).to have_http_status(:bad_request)
    expect(room.reload.panorama).to be_attached
  end
end
