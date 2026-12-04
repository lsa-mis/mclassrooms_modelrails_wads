# frozen_string_literal: true

class RoleMatrix
  include FactoryBot::Syntax::Methods

  attr_reader :workspace, :unit, :other_unit, :admin_user, :editor_user, :other_editor_user, :viewer_user

  def initialize
    @workspace = create(:workspace)
    Current.workspace = workspace
    @unit = create(:unit)
    @other_unit = create(:unit)
    @admin_user = create(:user)
    @editor_user = create(:user)
    @other_editor_user = create(:user)
    @viewer_user = create(:user)
    create(:membership, user: admin_user, workspace: workspace, role: Role.system_default!(:admin))
    [ editor_user, other_editor_user, viewer_user ].each do |u|
      create(:membership, user: u, workspace: workspace, role: Role.system_default!(:viewer))
    end
    create(:editor_assignment, user: editor_user, unit: unit)
    create(:editor_assignment, user: other_editor_user, unit: other_unit)
  end

  def room_in_unit = @room_in_unit ||= create(:room, unit: unit)
  def room_other_unit = @room_other_unit ||= create(:room, unit: other_unit)
  def room_no_unit = @room_no_unit ||= create(:room, unit: nil)
  def hidden_room_in_unit = @hidden_room_in_unit ||= create(:room, unit: unit, hidden_at: Time.current)
  def building = @building ||= create(:building)
end

module RoleMatrixHelpers
  def role_matrix = RoleMatrix.new

  def matrix_record(cast, name, extras = {})
    extras.key?(name) ? instance_exec(cast, &extras[name]) : cast.public_send(name)
  end
end

RSpec.configure { |config| config.include RoleMatrixHelpers, file_path: %r{spec/policies} }
