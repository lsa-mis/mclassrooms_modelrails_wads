# frozen_string_literal: true

module FormBuilderHelpers
  def tailwind_builder_for(user = User.new)
    TailwindFormBuilder.new(:user, user, vc_test_controller.view_context, {})
  end

  def user_with_first_name_error(message = "can't be blank")
    User.new.tap { |user| user.errors.add(:first_name, message) }
  end
end

RSpec.configure do |config|
  config.include FormBuilderHelpers, type: :component
end
