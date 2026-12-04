require "rails_helper"
require "deploy_credentials"

RSpec.describe DeployCredentials do
  describe ".paths" do
    def app_root = Pathname("/app")

    it "leaves Rails to pick credentials by RAILS_ENV when the deploy names none" do
      expect(described_class.paths({}, root: app_root)).to eq({})
    end

    it "leaves Rails to pick credentials by RAILS_ENV when the deploy's name is blank" do
      expect(described_class.paths({ "RAILS_CREDENTIALS_ENV" => " " }, root: app_root)).to eq({})
    end

    it "points a staging deploy at the staging credentials and key" do
      expect(described_class.paths({ "RAILS_CREDENTIALS_ENV" => "staging" }, root: app_root)).to eq(
        content_path: Pathname("/app/config/credentials/staging.yml.enc"),
        key_path: Pathname("/app/config/credentials/staging.key")
      )
    end

    it "refuses a name that is not a plain credentials name" do
      expect { described_class.paths({ "RAILS_CREDENTIALS_ENV" => "../../tmp/x" }, root: app_root) }
        .to raise_error(ArgumentError, /RAILS_CREDENTIALS_ENV/)
    end
  end

  describe ".deployment" do
    it "names a deploy after its credentials, so staging and production keep their backups apart" do
      expect(described_class.deployment({ "RAILS_CREDENTIALS_ENV" => "staging" })).to eq("staging")
    end

    it "falls back to the Rails environment" do
      expect(described_class.deployment({})).to eq(Rails.env)
    end
  end
end
