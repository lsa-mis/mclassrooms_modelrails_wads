class AddCodeOfConductAcceptedAtToUsers < ActiveRecord::Migration[8.1]
  def change
    add_column :users, :code_of_conduct_accepted_at, :datetime
  end
end
