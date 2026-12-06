FactoryBot.define do
  factory :floor_plan_hotspot do
    floor
    workspace { floor.workspace }
    room { association :room, building: floor.building, workspace: floor.workspace, floor: floor }
    points { [ [ 10.0, 10.0 ], [ 30.0, 10.0 ], [ 30.0, 25.0 ], [ 10.0, 25.0 ] ] }
    confirmed { true }
  end
end
