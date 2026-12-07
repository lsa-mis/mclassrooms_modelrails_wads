class CreateFloorPlanHotspots < ActiveRecord::Migration[8.2]
  def change
    create_table :floor_plan_hotspots do |t|
      t.references :workspace, null: false, foreign_key: true
      t.references :floor, null: false, foreign_key: true
      t.references :room, null: false, foreign_key: true, index: { unique: true }
      t.json :points, null: false
      t.boolean :confirmed, null: false, default: true
      t.string :plan_checksum

      t.timestamps
    end
  end
end
