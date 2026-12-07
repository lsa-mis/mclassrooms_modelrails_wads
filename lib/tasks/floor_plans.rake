# Dev machine only; needs tesseract. Saves unconfirmed shapes for an admin to review.
namespace :floor_plans do
  desc "Propose clickable shapes by tracing the classrooms on a building's plans: floor_plans:propose[BUILDING NAME]"
  task :propose, [ :building ] => :environment do |_task, args|
    abort "floor_plans:propose runs on a development machine only." unless Rails.env.development?
    abort "Usage: bin/rails 'floor_plans:propose[BUILDING NAME]'" if args[:building].blank?

    buildings = Building.where(name: args[:building])
    abort "No building named #{args[:building].inspect}." if buildings.none?

    buildings.each do |building|
      building.floors.each do |floor|
        created = FloorPlanTrace.propose_for(floor)
        untraced = Room.classroom.where(floor_id: floor.id).where.not(id: floor.floor_plan_hotspots.select(:room_id)).order(:room_number).pluck(:room_number)
        by_hand = floor.image_plan? && untraced.any? ? "; draw by hand: #{untraced.join(', ')}" : ""
        puts "#{building.name} floor #{floor.label}: #{created.size} proposed#{by_hand}"
      end
    end
  rescue FloorPlanTrace::Unavailable
    abort "tesseract was not found. Install it first (brew install tesseract)."
  end
end
