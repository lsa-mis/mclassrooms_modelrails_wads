# frozen_string_literal: true

module OperatorHelpers
  def sign_in_new_operator(**attributes)
    operator = create(:user, **attributes)
    Operatorship.grant!(user: operator)
    sign_in(operator)
    operator
  end
end

RSpec.configure do |config|
  config.include OperatorHelpers
end
