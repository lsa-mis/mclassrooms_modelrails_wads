class CreateAccessRequests < ActiveRecord::Migration[8.1]
  def change
    create_table :access_requests do |t|
      t.string :email_address, null: false
      t.string :note
      t.datetime :admitted_at
      t.references :admitted_by, foreign_key: { to_table: :users, on_delete: :nullify }
      t.datetime :declined_at
      t.datetime :digested_at, index: true
      t.timestamps
    end
    add_index :access_requests, :email_address, unique: true
  end
end
