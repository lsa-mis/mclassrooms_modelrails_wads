require "rails_helper"

RSpec.describe SyncRunPolicy do
  extras = { sync_run: ->(cast) { create(:sync_run) } }

  # Brief §14.1 (Task 4 table). Columns: admin, editor-in-unit,
  # editor-other-unit, viewer.
  sync_run_matrix = [
    [ :index?,   :sync_run, true, true,  true,  false ],
    [ :show?,    :sync_run, true, true,  true,  false ]
  ]

  it "answers no workspace-tier action verbs" do
    expect(described_class.new(role_matrix.admin_user, create(:sync_run))).not_to respond_to(:resume?, :refresh?)
  end

  sync_run_users = %i[admin_user editor_user other_editor_user viewer_user]

  sync_run_matrix.each do |action, record_name, *expected|
    sync_run_users.each_with_index do |user_name, i|
      it "#{action} on #{record_name} is #{expected[i]} for #{user_name}" do
        cast = role_matrix
        policy = described_class.new(cast.public_send(user_name), matrix_record(cast, record_name, extras))
        expect(policy.public_send(action)).to be expected[i]
      end
    end
  end
end
