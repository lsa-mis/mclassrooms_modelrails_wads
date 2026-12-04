require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "active_record/railtie"
require "active_storage/engine"
require "action_controller/railtie"
require "action_mailer/railtie"
require "action_mailbox/engine"
require "action_text/engine"
require "action_view/railtie"
require "action_cable/engine"
# require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

require_relative "../lib/fork_config"

module ModelrailsBase
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.2

    config.yjit = true

    config.action_mailer.deliver_later_queue_name = :mailers

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    # rubocop: house cops, loaded by RuboCop itself (.rubocop.yml require:), never by the app.
    config.autoload_lib(ignore: %w[assets tasks rubocop])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # config.time_zone = "Central Time (US & Canada)"
    # config.eager_load_paths << Rails.root.join("extras")

    # Pin the locale universe. Without this, `I18n.available_locales` is derived
    # from the load path — and `faker` (a development/test gem shipping ~350
    # locale files) makes that ~60 entries in test versus [:en] in production.
    # Since `I18n.translate` calls `enforce_available_locales!` before reaching
    # the backend, a user-supplied locale then resolves under test and raises
    # `I18n::InvalidLocale` in production. Pinning makes every environment agree.
    #
    # FORK SEAM: adding a language means adding it here as well as adding the
    # locale files. This is the one list that decides what the app will accept.
    config.i18n.available_locales = [ :en ]
    config.i18n.default_locale = :en

    # Don't generate system test files.
    config.generators.system_tests = nil

    config.x.signup.mode = ENV.fetch("SIGNUP_MODE", "invite_only").to_sym
    # Raw values; config/initializers/signup.rb turns each into true/false and refuses anything else.
    config.x.signup.access_requests = ENV.fetch("ACCESS_REQUESTS", "off")
    config.x.code_of_conduct.required = ENV.fetch("CODE_OF_CONDUCT", "off")

    # Off by default: the template avoids storing passwords. See /docs/developer/security (Password sign-in).
    config.x.authentication.passwords = ENV.fetch("AUTH_PASSWORDS", "disabled").to_sym

    # The instance's ceiling on Workspace#join_policy: invite only, unless SIGNUP_PERMITTED_JOIN_STRATEGIES
    # adds open_link. Per preset: app/docs/developer/presets-none.md and presets-open-saas.md.
    config.x.signup.permitted_join_strategies =
      ENV.fetch("SIGNUP_PERMITTED_JOIN_STRATEGIES", "invite").split(",").map { |s| s.strip.to_sym }

    # Tenancy preset configuration. See app/docs/developer/presets.md.
    # A fork's preset defaults to the one bin/fork recorded in .fork.yml.
    tenancy = ForkConfig.tenancy_env(config.root, env: ENV, test: Rails.env.test?)
    config.x.tenancy.onboarding          = tenancy.fetch("WORKSPACE_ON_SIGNUP", "personal").to_sym
    config.x.tenancy.workspace_creation  = ENV.fetch("TENANCY_WORKSPACE_CREATION", "enabled").to_sym
    config.x.tenancy.shared_workspace_slug = tenancy["TENANCY_SHARED_WORKSPACE_SLUG"]

    # Fork deviation (MiClassrooms Task 4): role slug granted by
    # User#join_shared_workspace to a user self-joining the shared workspace
    # under the :shared preset. The template hardcodes "member"; this knob
    # lets a fork override it (MiClassrooms sets TENANCY_SHARED_JOIN_ROLE=viewer
    # — see .env.example and app/lib/tenancy_config.rb#shared_join_role).
    # Default "member" preserves upstream behavior when unset.
    config.x.tenancy.shared_join_role = ENV.fetch("TENANCY_SHARED_JOIN_ROLE", "member")

    # Fork deviation (MiClassrooms Phase 0 Task 7): SSO-only posture — true
    # hides the email/password/magic-link form and passkey prompt from the sign-in page
    # and drops the GitHub OAuth button, leaving only Google + Okta (see
    # app/lib/auth_config.rb, app/views/sessions/new.html.erb,
    # OauthHelper#enabled_oauth_providers). Defaults to Rails.env.production?
    # so a fresh `cp .env.example .env` gets the permissive/dev-friendly
    # posture locally and in CI, same env-defaulting shape as the tenancy
    # knobs above. Validated in config/initializers/auth.rb.
    config.x.auth.sso_only =
      ENV.key?("AUTH_SSO_ONLY") ? ENV["AUTH_SSO_ONLY"] == "true" : Rails.env.production?

    # Fork deviation (MiClassrooms Phase 0 Task 7): Google OAuth domain
    # allowlist — comma-separated bare domains, split/stripped/downcased here; full
    # canonicalization (NFC + punycode, matching EmailNormalizer.normalize's
    # domain form) happens at read time in AuthConfig.allowed_google_domains,
    # because EmailNormalizer isn't autoloadable this early in boot. The
    # callback then does an exact array-inclusion check — no
    # end_with?/include? substring tricks (see
    # OmniauthCallbacksController#google_domain_allowed?). Empty/unset
    # disables the allowlist (every domain passes) — dev-friendly default.
    # Does NOT apply to Okta; org membership is Okta's own gate.
    config.x.auth.allowed_google_domains =
      ENV.fetch("ALLOWED_GOOGLE_DOMAINS", "").split(",").map { |d| d.strip.downcase }.reject(&:empty?)
  end
end
