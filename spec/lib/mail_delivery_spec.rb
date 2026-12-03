require "rails_helper"
require "mail_delivery"

RSpec.describe MailDelivery do
  def postmark_env = { "RAILS_HOST" => "app.example.org", "SMTP_ADDRESS" => "smtp.postmarkapp.com" }
  def postmark_login = { smtp: { user_name: "token", password: "token" } }

  describe ".smtp_settings" do
    it "reads the server from the environment and the login from credentials" do
      expect(described_class.smtp_settings(postmark_env, postmark_login)).to include(
        address: "smtp.postmarkapp.com", user_name: "token", password: "token", authentication: :plain
      )
    end

    it "no longer takes the login from the environment" do
      env = postmark_env.merge("SMTP_USERNAME" => "old", "SMTP_PASSWORD" => "old")

      settings = described_class.smtp_settings(env, {})

      expect(settings).to include(user_name: nil, password: nil)
    end

    it "defaults the port to submission and the HELO domain to RAILS_HOST" do
      expect(described_class.smtp_settings(postmark_env, postmark_login)).to include(port: 587, domain: "app.example.org")
    end

    it "takes an explicit port and domain" do
      env = postmark_env.merge("SMTP_PORT" => "2525", "SMTP_DOMAIN" => "mail.example.org")

      settings = described_class.smtp_settings(env, postmark_login)

      expect(settings).to include(port: 2525, domain: "mail.example.org")
    end
  end
end
