# frozen_string_literal: true

module RequiredProductionConfigHelpers
  def stripe_catalog_entry(**overrides)
    {
      "home" => "credentials", "required" => "optional", "secret" => true,
      "purpose" => "Charges cards", "where" => "Stripe dashboard", "set_with" => "credentials:edit",
      "step" => 4, "example" => "<from Stripe → Developers → API keys>"
    }.merge(overrides.transform_keys(&:to_s))
  end
end

RSpec.configure do |config|
  config.include RequiredProductionConfigHelpers
end
