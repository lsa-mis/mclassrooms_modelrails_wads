valid_modes = %i[open invite_only]
unless valid_modes.include?(Rails.configuration.x.signup.mode)
  raise "Invalid SIGNUP_MODE: #{Rails.configuration.x.signup.mode.inspect}. " \
        "Must be one of: #{valid_modes.join(', ')}"
end

# A bare YAML `on` in deploy.yml reaches ENV as "true", so both spellings count.
on_off_values = { "on" => true, "true" => true, "off" => false, "false" => false, "" => false }
on_off = lambda do |name, value|
  on_off_values.fetch(value.to_s.strip.downcase) do
    raise "Invalid #{name}: #{value.inspect}. Must be one of: on, true, off, false (or blank for off)"
  end
end

access_requests = Rails.configuration.x.signup.access_requests
unless access_requests.in?([ true, false ])
  access_requests = on_off.call("ACCESS_REQUESTS", access_requests)
  Rails.configuration.x.signup.access_requests = access_requests
end

if access_requests && Rails.configuration.x.signup.mode != :invite_only
  raise "ACCESS_REQUESTS=on requires SIGNUP_MODE=invite_only (open sign-up has no waitlist to join)"
end

# Join-strategy allowlist: the instance ceiling on per-workspace join_policy.
# :invite is always permitted (it's the universal default); operators opt in
# to additional strategies via SIGNUP_PERMITTED_JOIN_STRATEGIES.
valid_strategies = %i[invite open_link]
unknown_strategies = Rails.configuration.x.signup.permitted_join_strategies - valid_strategies
if unknown_strategies.any?
  raise "Unknown SIGNUP_PERMITTED_JOIN_STRATEGIES: #{unknown_strategies.join(', ')}. " \
        "Must be a subset of: #{valid_strategies.join(', ')}"
end
unless Rails.configuration.x.signup.permitted_join_strategies.include?(:invite)
  raise "SIGNUP_PERMITTED_JOIN_STRATEGIES must include :invite (the universal default)"
end

code_of_conduct = Rails.configuration.x.code_of_conduct
code_of_conduct_required = code_of_conduct.required
unless code_of_conduct_required.in?([ true, false ])
  code_of_conduct_required = on_off.call("CODE_OF_CONDUCT", code_of_conduct_required)
  code_of_conduct.required = code_of_conduct_required
end

if code_of_conduct_required
  # Runs once the locale files are loaded; every signed-in request compares against this date.
  Rails.application.config.after_initialize do
    revised_on = begin
      User.code_of_conduct_revised_on
    rescue StandardError
      nil
    end
    unless revised_on.is_a?(Date)
      raise "CODE_OF_CONDUCT is on, but code_of_conduct.revised_on in config/locales is not a date such as \"2026-11-30\""
    end
  end
end
