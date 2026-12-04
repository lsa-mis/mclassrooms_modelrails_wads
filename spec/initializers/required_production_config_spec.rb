require "rails_helper"

# The initializer defines RequiredProductionConfig and calls .check! only when
# booting a real production process, so loading it here is side-effect free.
load Rails.root.join("config/initializers/required_production_config.rb").to_s unless defined?(RequiredProductionConfig)

RSpec.describe RequiredProductionConfig do
  def real_host_env = { "RAILS_HOST" => "app.example.org" }

  def mailing_env = real_host_env.merge("SMTP_ADDRESS" => "smtp.postmarkapp.com")

  def backup_bucket_env = { "OBJECT_STORAGE_BUCKET" => "app-backups", "OBJECT_STORAGE_REGION" => "auto" }

  def booting_env = mailing_env.merge(backup_bucket_env)

  def smtp_credentials = { smtp: { user_name: "token", password: "token" } }

  def booting_credentials = smtp_credentials.merge(object_storage: { access_key_id: "id", secret_access_key: "secret" })

  def encryption_keys = { primary_key: "p", deterministic_key: "d", key_derivation_salt: "s" }

  describe ".check!" do
    it "raises when RAILS_HOST is unset" do
      expect { described_class.check!({}) }
        .to raise_error(RuntimeError, /RAILS_HOST is unset/)
    end

    it "raises when RAILS_HOST is blank" do
      expect { described_class.check!({ "RAILS_HOST" => "  " }) }
        .to raise_error(RuntimeError, /RAILS_HOST is unset/)
    end

    it "raises on the Rails default placeholder example.com" do
      expect { described_class.check!({ "RAILS_HOST" => "example.com" }) }
        .to raise_error(RuntimeError, /"example\.com"/)
    end

    it "raises on a bin/fork .example placeholder" do
      expect { described_class.check!({ "RAILS_HOST" => "my_app.example" }) }
        .to raise_error(RuntimeError, /"my_app\.example"/)
    end

    it "raises on the .env.example sample value app.example.com" do
      expect { described_class.check!({ "RAILS_HOST" => "app.example.com" }) }
        .to raise_error(RuntimeError, /preflight failed/)
    end

    it "accepts a real hostname" do
      expect { described_class.check!(booting_env, booting_credentials) }
        .not_to raise_error
    end

    it "accepts a hostname that merely contains the word example" do
      expect { described_class.check!(booting_env.merge("RAILS_HOST" => "goodexample.io"), booting_credentials) }
        .not_to raise_error
    end

    # Sign-in is an email; a box that mails localhost:25 boots healthy and nobody can sign in (#1318).
    describe "outbound mail" do
      it "gives a staging command that works, because --environment staging refuses" do
        expect { described_class.check!(real_host_env) }.to raise_error(RuntimeError) { |error|
          expect(error.message).to include("RAILS_CREDENTIALS_ENV=staging")
          expect(error.message).not_to include("--environment staging")
        }
      end

      it "raises when SMTP_ADDRESS is unset" do
        expect { described_class.check!(real_host_env) }
          .to raise_error(RuntimeError, /SMTP_ADDRESS is unset/)
      end

      [ "localhost", "127.0.0.1" ].each do |address|
        it "raises on #{address.inspect}, where Rails mails by default" do
          expect { described_class.check!(real_host_env.merge("SMTP_ADDRESS" => address)) }
            .to raise_error(RuntimeError, /#{Regexp.escape(address.inspect)}/)
        end
      end

      it "raises on the rails new placeholder" do
        expect { described_class.check!(real_host_env.merge("SMTP_ADDRESS" => "smtp.example.com")) }
          .to raise_error(RuntimeError, /"smtp\.example\.com"/)
      end

      it "raises on the bin/fork placeholder" do
        expect { described_class.check!(real_host_env.merge("SMTP_ADDRESS" => "mail.my_app.example")) }
          .to raise_error(RuntimeError, /"mail\.my_app\.example"/)
      end

      it "raises when the address is real but the password in credentials is blank, since every send would be refused" do
        expect { described_class.check!(booting_env, { smtp: { user_name: "token", password: " " } }) }
          .to raise_error(RuntimeError, /smtp\.password is unset/)
      end

      it "raises when the address is real but the credentials hold no login" do
        expect { described_class.check!(booting_env, {}) }
          .to raise_error(RuntimeError, /smtp\.user_name and smtp\.password are unset/)
      end

      it "no longer accepts a login from the environment" do
        env = booting_env.merge("SMTP_USERNAME" => "token", "SMTP_PASSWORD" => "token")

        expect { described_class.check!(env, {}) }
          .to raise_error(RuntimeError, /smtp\.user_name and smtp\.password are unset/)
      end

      it "names the fix and the doc in the message" do
        described_class.check!(real_host_env)
        raise "expected check! to raise"
      rescue RuntimeError => e
        expect(e.message).to include("SMTP_ADDRESS")
        expect(e.message).to include("credentials:edit --environment production")
        expect(e.message).to include("/docs/developer/deployment")
      end
    end

    it "names the fix and the opt-out in the message" do
      described_class.check!({})
      raise "expected check! to raise"
    rescue RuntimeError => e
      expect(e.message).to include("env.clear")
      expect(e.message).to include("git rm config/initializers/required_production_config.rb")
      expect(e.message).to include("/docs/developer/deployment")
    end

    # Personal data is encrypted at rest (#902); without keys the app boots,
    # /up reports healthy, and the first user read raises.
    describe "Active Record encryption keys" do
      it "raises when neither credentials nor config carry the keys" do
        expect { described_class.check!(booting_env, booting_credentials, {}) }
          .to raise_error(RuntimeError, /active_record_encryption/)
      end

      it "names the missing key" do
        credentials = booting_credentials.merge(active_record_encryption: encryption_keys.except(:deterministic_key))

        expect { described_class.check!(booting_env, credentials, {}) }
          .to raise_error(RuntimeError, /deterministic_key/)
      end

      it "accepts keys from the credentials" do
        credentials = booting_credentials.merge(active_record_encryption: encryption_keys)

        expect { described_class.check!(booting_env, credentials, {}) }
          .not_to raise_error
      end

      it "accepts keys from the encryption config (the environment-variable path)" do
        expect { described_class.check!(booting_env, booting_credentials, encryption_keys) }
          .not_to raise_error
      end

      it "tells a missing-keys deploy to run bin/encryption-setup and points at the credentials section" do
        described_class.check!(booting_env, booting_credentials, {})
        raise "expected check! to raise"
      rescue RuntimeError => e
        expect(e.message).to include("bin/encryption-setup", "deployment#what-production-credentials-hold")
        expect(e.message).not_to include("db:encryption:init")
        expect(e.message).not_to include("/docs/developer/forking")
      end
    end

    describe "database backups" do
      it "boots with backups off, and says so in the log" do
        logger = instance_double(Logger, warn: nil)

        expect { described_class.check!(mailing_env, smtp_credentials, logger: logger) }.not_to raise_error
        expect(logger).to have_received(:warn).with(/Backups are off.*BACKUP_PATH/m)
      end

      it "raises when a bucket is named without its region" do
        env = mailing_env.merge(backup_bucket_env.except("OBJECT_STORAGE_REGION"))

        expect { described_class.check!(env, booting_credentials) }
          .to raise_error(RuntimeError, /OBJECT_STORAGE_BUCKET is set but OBJECT_STORAGE_REGION is unset/)
      end

      it "raises when the bucket's key is missing from the credentials" do
        expect { described_class.check!(booting_env, smtp_credentials) }
          .to raise_error(RuntimeError, /object_storage\.access_key_id and object_storage\.secret_access_key are unset/)
      end

      it "accepts a mounted folder in place of a bucket" do
        expect { described_class.check!(mailing_env.merge("BACKUP_PATH" => "/backups"), smtp_credentials) }
          .not_to raise_error
      end

      it "refuses a folder and a bucket at once, since a backup goes to one place" do
        expect { described_class.check!(booting_env.merge("BACKUP_PATH" => "/backups"), booting_credentials) }
          .to raise_error(RuntimeError, /BACKUP_PATH and OBJECT_STORAGE_BUCKET are both set/)
      end

      it "names the fix, the doc and the opt-out in the message" do
        described_class.check!(booting_env, smtp_credentials)
        raise "expected check! to raise"
      rescue RuntimeError => e
        expect(e.message).to include("credentials:edit --environment production")
        expect(e.message).to include("/docs/developer/backups")
        expect(e.message).to include("git rm config/initializers/required_production_config.rb")
        expect(e.message).to include("BACKUP_PATH")
      end
    end
  end

  describe ".placeholder?" do
    [ "<from Stripe → Developers → API keys>", "[secret]", "REPLACE_ME", "paste-here", "CHANGEME", "change_me",
      "your_api_key", "YOUR SECRET", "TODO", "todo: get from stripe", "xxxx", "example",
      "your_google_client_id", "YOUR_GOOGLE_CLIENT_ID", "your_github_client_secret" ].each do |value|
      it "is true for #{value.inspect}" do
        expect(described_class.placeholder?(value)).to be(true)
      end
    end

    [ "sk_live_51Habc", "pm-token-1234", "a1b2c3", "postmark", "yourself_token", "changelog", "", nil, 42, { "a" => 1 },
      "Todo4Ever!", "todolist-app", "your-app@acme.io", "change-alerts@acme.io", "paste-bin-svc", "your abcd efgh ijkl",
      "todo-app.io", "todo-backups", "todo-app@mg.acme.io", "yourcompany-oauth-8f3a2c", "Ov23liYourAbc123",
      "your_token_8f3a2c" ].each do |value|
      it "is false for #{value.inspect}" do
        expect(described_class.placeholder?(value)).to be(false)
      end
    end
  end

  describe "placeholder credentials" do
    def refusals_for(credentials) = described_class.refusals(mailing_env, credentials, encryption_keys)

    it "refuses a placeholder SMTP login" do
      refusals = refusals_for(smtp: { user_name: "REPLACE_ME", password: "REPLACE_ME" })

      expect(refusals.join).to include("smtp.user_name and smtp.password look like placeholders")
    end

    it "refuses a present OAuth client id that is a placeholder" do
      refusals = refusals_for(smtp_credentials.merge(oauth: { google: { client_id: "<from Google>", client_secret: "x1" } }))

      expect(refusals.join).to include("oauth.google.client_id").and include('"Sign in with Google"')
    end

    it "refuses an OAuth client id with no secret" do
      refusals = refusals_for(smtp_credentials.merge(oauth: { github: { client_id: "real-id" } }))

      expect(refusals.join).to include("oauth.github.client_secret")
    end

    it "refuses an OAuth client id with a placeholder secret" do
      refusals = refusals_for(smtp_credentials.merge(oauth: { github: { client_id: "real-id", client_secret: "REPLACE_ME" } }))

      expect(refusals.join).to include("oauth.github.client_secret")
    end

    it "accepts absent OAuth credentials" do
      expect(refusals_for(smtp_credentials)).to be_empty
    end

    it "accepts a real OAuth pair" do
      credentials = smtp_credentials.merge(oauth: { google: { client_id: "real-id", client_secret: "real-secret" } })

      expect(refusals_for(credentials)).to be_empty
    end
  end

  describe ".refused_inputs" do
    def refused(env: mailing_env, credentials: smtp_credentials, keys: encryption_keys)
      described_class.refused_inputs(env, credentials, keys)
    end

    it "names nothing for a configuration production boots on" do
      expect(refused).to eq({})
    end

    it "names each refused environment value as a placeholder" do
      expect(refused(env: { "RAILS_HOST" => "app.acme.example", "SMTP_ADDRESS" => "localhost" }))
        .to eq("RAILS_HOST" => :placeholder, "SMTP_ADDRESS" => :placeholder)
    end

    it "names each refused credential and key, as missing or a placeholder" do
      expect(refused(credentials: { smtp: { user_name: "", password: "REPLACE_ME" } }, keys: {}))
        .to eq("smtp.user_name" => :missing, "active_record_encryption.primary_key" => :missing,
               "active_record_encryption.deterministic_key" => :missing, "active_record_encryption.key_derivation_salt" => :missing)
    end

    it "names the OAuth input its refusal names" do
      expect(refused(credentials: smtp_credentials.merge(oauth: { google: { client_id: "real-id" } })))
        .to eq("oauth.google.client_secret" => :missing)
    end

    it "names nothing for an OAuth secret without an id" do
      expect(refused(credentials: smtp_credentials.merge(oauth: { google: { client_secret: "REPLACE_ME" } }))).to eq({})
    end

    it "names both backup destinations when both are set" do
      expect(refused(env: mailing_env.merge("BACKUP_PATH" => "/backups", "OBJECT_STORAGE_BUCKET" => "b")))
        .to eq("BACKUP_PATH" => :conflict, "OBJECT_STORAGE_BUCKET" => :conflict)
    end
  end

  describe ".refusals" do
    it "says deploy, not redeploy, since deploy:check shows them before the first deploy" do
      expect(described_class.refusals({}, {}, {}).join).not_to include("redeploy")
    end

    it "lists every refusal at once, in the order a boot meets them" do
      refusals = described_class.refusals({ "OBJECT_STORAGE_BUCKET" => "app-backups" }, {}, {})

      expect(refusals.map { |refusal| refusal.lines.first }).to match([
        /RAILS_HOST is unset/, /SMTP_ADDRESS is unset/, /encryption keys are missing/, /OBJECT_STORAGE_REGION is unset/
      ])
    end

    it "lists nothing for a configuration production boots on, backups off included" do
      expect(described_class.refusals(mailing_env, smtp_credentials, encryption_keys)).to be_empty
    end
  end

  describe "boot wiring" do
    it "fires only for real production boots, sparing build-time asset precompile" do
      source = Rails.root.join("config/initializers/required_production_config.rb").read

      wiring = source.lines.last

      expect(wiring).to include("Rails.env.production?")
      expect(wiring).to include('ENV["SECRET_KEY_BASE_DUMMY"]')
    end
  end
end

# Host authorization is production-only config, so (like the tenancy
# initializer spec) we assert the source of truth rather than booting a
# production process per example.
RSpec.describe "config/environments/production.rb host authorization" do
  def production_config = Rails.root.join("config/environments/production.rb").read

  it "derives config.hosts from RAILS_HOST (DNS-rebinding protection on by default)" do
    line = production_config.lines.find { |l| l.strip.start_with?("config.hosts") }

    expect(line).to include('ENV["RAILS_HOST"]')
  end

  it "excludes /up from host authorization so the Kamal healthcheck cannot be blocked" do
    line = production_config.lines.find { |l| l.strip.start_with?("config.host_authorization") }

    expect(line).to include('request.path == "/up"')
  end

  it "decrypts the credentials a deploy names in RAILS_CREDENTIALS_ENV, before anything reads them" do
    source = production_config

    wiring = source.index("config.credentials.merge!(DeployCredentials.paths(ENV))")

    expect(wiring).not_to be_nil
    expect(wiring).to be < source.index("MailDelivery.smtp_settings")
  end

  it "takes its SMTP settings from MailDelivery, so a provider is a change of secrets" do
    expect(production_config).to include("config.action_mailer.smtp_settings = MailDelivery.smtp_settings(ENV)")
  end

  it "lets a failed delivery fail its job instead of vanishing" do
    expect(production_config).to include("config.action_mailer.raise_delivery_errors = true")
  end
end
