require "rails_helper"

RSpec.describe "Floor plan room cards", type: :request do
  def floor_plan_card_for_room_with_five_features
    workspace = stub_shared_workspace("rooms-floor-plan-cards-workspace")
    building = create(:building, workspace: workspace, name: "Mason Hall")
    floor = create(:floor, building: building, workspace: workspace, label: "2")
    room = create(:room, building: building, workspace: workspace, floor: floor, room_number: "1200", facility_code: "MLB1001")
    %w[seating_fixed projdigit lecturecap doccam whtbrd].each do |code|
      create(:room_characteristic, room: room, workspace: workspace, short_code: code, description: "Media: #{code}")
    end
    sign_in(membership_with("viewer"))
    get building_floor_path(room.building, room.floor)
    Capybara.string(response.body).all("li").find { |li| li.has_link?("1200 Mason Hall") }
  end

  it "holds every feature behind one Features toggle" do
    card = floor_plan_card_for_room_with_five_features

    expect(card).to have_css("details summary", text: I18n.t("rooms.row.features"))
    expect(card.all("details ul li", visible: :all).size).to eq(5)
  end

  it "shows no feature chips outside the toggle" do
    card = floor_plan_card_for_room_with_five_features

    expect(card.all(:xpath, ".//ul[not(ancestor::details)]", visible: :all)).to be_empty
    expect(card).to have_no_text(%r{\+\d+ more feature})
  end
end
