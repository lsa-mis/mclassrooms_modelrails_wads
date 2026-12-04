require "rails_helper"
require "rake"

RSpec.describe "Tenancy rake tasks" do
  before(:all) { RakeTasks.load_once }

  describe "tenancy:owner_setup_link" do
    around do |example|
      original = ENV["APP_HOST"]
      example.run
      original.nil? ? ENV.delete("APP_HOST") : ENV["APP_HOST"] = original
    end

    def create_owner
      create(:user, email_address: "owner@acme.test")
    end

    def run_task(*args)
      Rake::Task["tenancy:owner_setup_link"].reenable
      captured = StringIO.new
      original = $stdout
      $stdout = captured
      Rake::Task["tenancy:owner_setup_link"].invoke(*args)
      captured.string
    ensure
      $stdout = original
    end

    it "prints a link on the configured host, valid for the token lifetime" do
      owner = create_owner
      ENV["APP_HOST"] = "acme.example.com"

      output = run_task(owner.email_address)

      expect(output).to include("acme.example.com")
      expect(output).to include("15 minutes")
    end

    it "prints a link on the mailer's host when APP_HOST is unset" do
      owner = create_owner
      ENV.delete("APP_HOST")
      allow(ActionMailer::Base).to receive(:default_url_options).and_return(host: "mail.example.com")

      output = run_task(owner.email_address)

      expect(output).to include("://mail.example.com:3000/magic_link_callback/")
      expect(output).not_to include("localhost")
    end

    it "mints a usable token — the printed link resolves back to the owner" do
      owner = create_owner

      output = run_task(owner.email_address)

      token = output[%r{/magic_link_callback/([^/\s]+)}, 1]
      record = MagicLinkToken.find_valid(token)
      expect(record.email).to eq(owner.email_address)
      expect(record.intent).to eq("set_password")
    end

    it "falls back to TENANCY_OWNER_EMAIL when no email arg is given" do
      owner = create_owner
      ENV["TENANCY_OWNER_EMAIL"] = owner.email_address

      output = run_task

      expect(output).to include(owner.email_address)
    ensure
      ENV.delete("TENANCY_OWNER_EMAIL")
    end
  end
end
