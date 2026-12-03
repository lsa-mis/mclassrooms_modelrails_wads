# frozen_string_literal: true

# The recipient and cadence setup shared by the digest job and digest mailer specs.
module DigestHelpers
  def user_with_utc_preferences
    create(:user).tap { |user| user.create_preferences!(timezone: "UTC") }
  end

  def set_email_frequency(user, frequency, **attributes)
    preferences = user.preferences.notification_preferences.deep_dup
    preferences["delivery_methods"]["email"]["frequency"] = frequency
    user.preferences.update!(notification_preferences: preferences, **attributes)
  end
end

RSpec.configure do |config|
  config.include DigestHelpers
end
