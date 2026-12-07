module FloorScoped
  extend ActiveSupport::Concern

  included do
    include DirectoryScoped
    before_action :set_building, :set_floor
  end

  private

  def set_building
    @building = Building.for_current_workspace.find_by!(bldrecnbr: params[:building_id])
  end

  def set_floor
    @floor = @building.floors.find_by!(label: params[:floor_id] || params[:id])
  end
end
