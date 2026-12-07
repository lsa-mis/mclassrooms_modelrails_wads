require "rails_helper"

RSpec.describe "floor_plans:propose" do
  before(:all) { RakeTasks.load_once }
  before { Rake::Task["floor_plans:propose"].reenable }

  def run_task(*args) = Rake::Task["floor_plans:propose"].invoke(*args)

  def as_development
    allow(Rails.env).to receive(:development?).and_return(true)
  end

  it "refuses to run outside development" do
    expect { run_task("Mason Hall") }.to raise_error(SystemExit).and output(/development machine only/).to_stderr
  end

  it "asks for a building name" do
    as_development

    expect { run_task }.to raise_error(SystemExit).and output(/Usage/).to_stderr
  end

  it "reports an unknown building" do
    as_development

    expect { run_task("Nowhere Hall") }.to raise_error(SystemExit).and output(/No building named/).to_stderr
  end

  it "says how many shapes it proposed on each floor" do
    as_development
    floor = create(:floor, label: "2", building: create(:building, name: "Mason Hall"))
    allow(FloorPlanTrace).to receive(:propose_for).with(floor).and_return([ :a, :b ])

    expect { run_task("Mason Hall") }.to output(/Mason Hall floor 2: 2 proposed/).to_stdout
  end

  it "names the rooms it found no shape for" do
    as_development
    floor = create(:floor, label: "2", building: create(:building, name: "Mason Hall"))
    floor.plan.attach(io: file_fixture("room.jpg").open, filename: "plan.jpg", content_type: "image/jpeg")
    traced = create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1200")
    create(:room, floor: floor, building: floor.building, workspace: floor.workspace, room_number: "1201")
    allow(FloorPlanTrace).to receive(:propose_for).with(floor) do
      [ create(:floor_plan_hotspot, floor: floor, room: traced, confirmed: false) ]
    end

    expect { run_task("Mason Hall") }.to output(/Mason Hall floor 2: 1 proposed; draw by hand: 1201/).to_stdout
  end

  it "explains when tesseract is not installed" do
    as_development
    create(:floor, building: create(:building, name: "Mason Hall"))
    allow(FloorPlanTrace).to receive(:propose_for).and_raise(FloorPlanTrace::Unavailable)

    expect { run_task("Mason Hall") }.to raise_error(SystemExit).and output(/tesseract was not found/).to_stderr
  end
end
