# Dev machine only; needs tesseract. Saves unconfirmed shapes for an admin to review.
namespace :floor_plans do
  desc "Propose clickable shapes from the room numbers printed on a building's plans: floor_plans:propose[BUILDING NAME]"
  task :propose, [ :building ] => :environment do |_task, args|
    abort "floor_plans:propose runs on a development machine only." unless Rails.env.development?
    abort "Usage: bin/rails 'floor_plans:propose[BUILDING NAME]'" if args[:building].blank?

    buildings = Building.where(name: args[:building])
    abort "No building named #{args[:building].inspect}." if buildings.none?

    buildings.each do |building|
      building.floors.each do |floor|
        created = FloorPlanOcr.propose_for(floor)
        puts "#{building.name} floor #{floor.label}: #{created.size} proposed"
      end
    end
  rescue Errno::ENOENT
    abort "tesseract was not found. Install it first (brew install tesseract)."
  end
end
