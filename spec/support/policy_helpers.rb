# frozen_string_literal: true

# Builds the described policy for a member of a new current workspace, over that workspace.
module PolicyHelpers
  def policy_for_current_workspace_member(role: nil)
    Current.workspace = create(:workspace)
    user = add_member(Current.workspace, role: role).user
    described_class.new(user, Current.workspace)
  end
end

RSpec.configure do |config|
  config.include PolicyHelpers
end
