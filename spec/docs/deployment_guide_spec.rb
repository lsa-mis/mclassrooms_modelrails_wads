# frozen_string_literal: true

require "rails_helper"
require "kamal"
require "commonmarker"

RSpec.describe "the deployment guide" do
  def deployment_guide = guide_page_source("developer/deployment")

  def deployment_guide_blocks(language) = deployment_guide.scan(/```#{language}\n(.*?)```/m).flatten

  def deployment_guide_fenced(language, marker) = deployment_guide_blocks(language).find { |block| block.include?(marker) }

  def kamal_option_docs(name) = YAML.load_file(File.join(Gem.loaded_specs["kamal"].full_gem_path, "lib/kamal/configuration/docs/#{name}.yml"))[name]

  it "sets RAILS_HOST and the proxy before the step that deploys" do
    example = deployment_guide_fenced("yaml", "RAILS_HOST")

    expect(deployment_guide.index(example)).to be < deployment_guide.index("### 5. Point DNS, then deploy")
    expect(YAML.safe_load(example).dig("env", "clear", "RAILS_HOST")).to be_present
    expect(YAML.safe_load(example).dig("proxy", "ssl")).to be(true)
  end

  it "reads each deploy key through fnox in a form Kamal's secrets parser runs" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, ".kamal"))
      File.write(File.join(dir, ".kamal/secrets"), deployment_guide_fenced("bash", "fnox get").to_s)
      File.write(File.join(dir, ".kamal/secrets.staging"), deployment_guide_fenced("bash", "fnox --profile staging get").to_s)
      fnox = File.join(dir, "fnox")
      File.write(fnox, "#!/bin/sh\necho \"decrypted $*\"\n")
      File.chmod(0o755, fnox)

      original = ENV.fetch("RAILS_MASTER_KEY", nil)
      path = ENV.fetch("PATH")
      production, staging = begin
        ENV["PATH"] = "#{dir}:#{path}"
        ENV.delete("RAILS_MASTER_KEY")
        Dir.chdir(dir) { [ Kamal::Secrets.new["RAILS_MASTER_KEY"], Kamal::Secrets.new(destination: "staging")["RAILS_MASTER_KEY"] ] }
      ensure
        ENV["PATH"] = path
        original.nil? ? ENV.delete("RAILS_MASTER_KEY") : ENV["RAILS_MASTER_KEY"] = original
      end

      expect(production).to eq("decrypted get RAILS_MASTER_KEY")
      expect(staging).to eq("decrypted --profile staging get RAILS_MASTER_KEY")
    end
  end

  it "keeps the secrets files' order around fnox: the environment first, the key file last" do
    Dir.mktmpdir do |dir|
      FileUtils.mkdir_p(File.join(dir, ".kamal"))
      FileUtils.mkdir_p(File.join(dir, "config/credentials"))
      File.write(File.join(dir, ".kamal/secrets"), deployment_guide_fenced("bash", "fnox get").to_s)
      File.write(File.join(dir, "config/credentials/production.key"), "key-from-file\n")
      original = ENV.fetch("RAILS_MASTER_KEY", nil)
      path = ENV.fetch("PATH")
      from_env, from_file = begin
        ENV["PATH"] = "#{dir}:#{path}"
        Dir.chdir(dir) do
          ENV["RAILS_MASTER_KEY"] = "key-from-env"
          env_key = Kamal::Secrets.new["RAILS_MASTER_KEY"]
          ENV.delete("RAILS_MASTER_KEY")
          [ env_key, Kamal::Secrets.new["RAILS_MASTER_KEY"] ]
        end
      ensure
        ENV["PATH"] = path
        original.nil? ? ENV.delete("RAILS_MASTER_KEY") : ENV["RAILS_MASTER_KEY"] = original
      end

      expect(from_env).to eq("key-from-env")
      expect(from_file).to eq("key-from-file")
    end
  end

  it "keeps production's key under a provider that staging's identities can't open" do
    stored = deployment_guide.scan(/^fnox set RAILS_MASTER_KEY --provider (\S+)(.*)$/)
    production = stored.reject { |_, rest| rest.include?("--profile") }.map(&:first)
    staging = stored.select { |_, rest| rest.include?("--profile staging") }.map(&:first)

    expect(production.size).to eq(1)
    expect(staging.size).to eq(1)
    expect(production).not_to eq(staging)
    expect(deployment_guide_fenced("toml", "recipients")).to include("[providers.#{production.first}]", "[providers.#{staging.first}]")
  end

  it "switches to ghcr.io with a registry block Kamal accepts" do
    example = YAML.safe_load(deployment_guide_fenced("yaml", "ghcr.io").to_s).to_h

    expect(example.dig("registry", "password")).to eq([ "KAMAL_REGISTRY_PASSWORD" ])
    expect {
      Kamal::Configuration::Validator::Registry.new(example["registry"], example: kamal_option_docs("registry"), context: "registry").validate!
    }.not_to raise_error
  end

  it "shows a proxy behind another TLS terminator that Kamal accepts" do
    example = YAML.safe_load(deployment_guide_fenced("yaml", "http_port").to_s).to_h

    expect(example.dig("proxy", "ssl")).to be(false)
    expect {
      Kamal::Configuration::Validator::Proxy.new(example["proxy"], example: kamal_option_docs("proxy"), context: "proxy").validate!
    }.not_to raise_error
  end

  it "pins every action it shows by commit SHA, with the version beside it" do
    uses = deployment_guide_blocks("yaml").join.scan(/uses: (\S+)(.*)$/)

    expect(uses).not_to be_empty
    expect(uses).to all(satisfy { |action, comment| action.match?(/@\h{40}\z/) && comment.match?(/# v\d/) })
  end

  it "names only backup tasks that exist" do
    require "rake"
    RakeTasks.load_once
    named = (deployment_guide + Rails.root.join("app/docs/developer/backups.md").read).scan(/bin\/rails '?(backup:\w+)/).flatten.uniq

    expect(named).to include("backup:now", "backup:status", "backup:restore")
    expect(named.reject { |task| Rake::Task.task_defined?(task) }).to be_empty
  end

  it "names every credential the code reads" do
    keys = CodeReads.credential_keys

    expect(keys).to include("smtp", "active_record_encryption", "oauth.google.client_id")
    expect(keys.reject { |key| deployment_guide.include?("`#{key}") }).to be_empty
  end

  it "shows a finished production credentials file holding what the preflight requires" do
    sample = YAML.safe_load(deployment_guide_fenced("yaml", "secret_key_base").to_s).to_h

    expect(sample["secret_key_base"]).to be_present
    expect(sample.fetch("smtp").keys).to contain_exactly("user_name", "password")
    expect(sample.fetch("active_record_encryption").keys.map(&:to_sym)).to match_array(RequiredProductionConfig::ENCRYPTION_KEYS)
  end

  it "quotes the sentence db:encryption:init really prints" do
    rake = File.read(File.join(Gem.loaded_specs["activerecord"].full_gem_path, "lib/active_record/railties/databases.rake"))
    printed = rake[/task :init do\s*puts <<~MSG\n(.*?)MSG/m, 1].to_s

    expect(printed).to include("active_record_encryption:")
    expect(deployment_guide).to include(printed.lines.first[/[^#]+/].strip)
  end

  it "has every section that production's own messages point an operator to" do
    printers = %w[config/initializers/required_production_config.rb lib/deploy_check.rb app/models/database_backup.rb config/storage.yml]
    cited = printers.flat_map { |file| Rails.root.join(file).read.scan(%r{/docs/developer/([a-z0-9-]+) \(([^)\n]+?)(?: section)?\)}) }
    missing = cited.uniq.reject do |page, name|
      Rails.root.join("app/docs/developer/#{page}.md").read.scan(/^#+ (?:\d+\. )?(.+)$/).flatten.any? { |heading| heading.split(":").first == name }
    end

    expect(cited.map(&:first)).to include("deployment")
    expect(missing).to be_empty, "cited sections with no heading: #{missing.map { |page, name| "#{page} (#{name})" }.join('; ')}"
  end

  it "sends every backup message to the Backups page" do
    printers = %w[config/initializers/required_production_config.rb lib/deploy_check.rb app/models/database_backup.rb config/storage.yml
                  config/required_production_config.yml config/deploy.yml]
    stale = printers.select { |file| Rails.root.join(file).read.match?(/[Bb]ack up the database|[Bb]ackups?[^\n]*docs\/developer\/deployment/) }

    expect(stale).to be_empty, "still sends backups to Deployment: #{stale.join(', ')}"
  end

  it "gives a deploy-host check that matches what kamal config prints", :template_only do
    target = deployment_guide[/bin\/kamal config \| grep -A1 (\S+)/, 1]
    config = Dir.chdir(Rails.root) { Kamal::Configuration.create_from(config_file: Pathname("config/deploy.yml")) }
    printed = Kamal::Utils.redacted(config.to_h).to_yaml

    expect(target).to be_present
    expect(printed.lines.each_cons(2).find { |line, _| line.include?(target) }&.last).to match(/\A\s*- \S+/)
  end

  it "links only to headings it has" do
    ids = Commonmarker.to_html(deployment_guide, options: { extension: { header_ids: "", front_matter_delimiter: "---" } }).scan(/id="([^"]+)"/).flatten

    expect(deployment_guide.scan(/\]\(#([^)]+)\)/).flatten.uniq - ids).to be_empty
  end
end
