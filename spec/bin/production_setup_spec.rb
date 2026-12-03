# frozen_string_literal: true

require "rails_helper"
require "tmpdir"
require "open3"

load Rails.root.join("bin/production-setup")

RSpec.describe ProductionSetup do
  def with_root
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      root.join("bin").mkpath
      root.join("config/credentials").mkpath
      ProductionSetup::STEPS.each { |step| stub_step(root, step) }
      yield root
    end
  end

  def call_lines(root) = root.join("calls.log").exist? ? root.join("calls.log").read.lines(chomp: true) : []
  def calls(root) = call_lines(root).map { |line| line.split.first }

  def stub_step(root, step, exit_code: 0)
    script = root.join(step)
    script.write("#!/bin/sh\necho \"#{step} PRODUCTION_SETUP=$PRODUCTION_SETUP\" >> #{root.join('calls.log')}\nexit #{exit_code}\n")
    script.chmod(0o755)
  end

  def stored_login(root, text)
    key = SecureRandom.hex(16)
    root.join("config/credentials/production.key").write(key)
    ActiveSupport::EncryptedFile.new(content_path: root.join("config/credentials/production.yml.enc"),
                                     key_path: root.join("config/credentials/production.key"),
                                     env_key: "UNUSED_IN_SPEC", raise_if_missing_key: true).write(text)
  end

  def run_setup(root, output) = described_class.new(root: root.to_s, env: {}, output:).run

  it "runs mail, encryption, then fnox, in that order" do
    with_root do |root|
      status = run_setup(root, StringIO.new)

      expect(status).to eq(0)
      expect(calls(root)).to eq(%w[bin/mail-setup bin/encryption-setup bin/fnox-setup])
    end
  end

  it "skips mail when a login is already stored, and says so" do
    with_root do |root|
      stored_login(root, "smtp:\n  user_name: u\n  password: p\n")
      output = StringIO.new

      run_setup(root, output)

      expect(calls(root)).to eq(%w[bin/encryption-setup bin/fnox-setup])
      expect(output.string).to include("bin/mail-setup")
    end
  end

  it "runs mail when the credentials hold no login" do
    with_root do |root|
      stored_login(root, "secret_key_base: abc\n")

      run_setup(root, StringIO.new)

      expect(calls(root).first).to eq("bin/mail-setup")
    end
  end

  it "stops at the first failure and names the step to rerun" do
    with_root do |root|
      stub_step(root, "bin/encryption-setup", exit_code: 1)
      output = StringIO.new

      status = run_setup(root, output)

      expect(status).to eq(1)
      expect(calls(root)).to eq(%w[bin/mail-setup bin/encryption-setup])
      expect(output.string).to include("bin/encryption-setup")
      expect(output.string).not_to include("Commit")
    end
  end

  it "reminds to back up production.key when it stops after the key was made" do
    with_root do |root|
      root.join("config/credentials/production.key").write("made by bin/mail-setup")
      stub_step(root, "bin/fnox-setup", exit_code: 1)
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).to include("config/credentials/production.key", "password manager")
    end
  end

  it "says nothing about production.key when it stops before the key was made" do
    with_root do |root|
      stub_step(root, "bin/mail-setup", exit_code: 1)
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).not_to include("production.key")
    end
  end

  it "tells each script it runs inside bin/production-setup, so their own endings stay short" do
    with_root do |root|
      run_setup(root, StringIO.new)

      expect(call_lines(root)).to all(end_with("PRODUCTION_SETUP=1"))
    end
  end

  it "warns that git shows the credentials decrypted" do
    with_root do |root|
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).to include("git diff, git show and git log -p show the credentials decrypted")
    end
  end

  it "ends with what to commit and what to back up, once" do
    with_root do |root|
      output = StringIO.new

      run_setup(root, output)

      expect(output.string.scan("Commit").size).to eq(1)
      expect(output.string).to include("config/credentials/production.yml.enc", "fnox.toml",
                                        "config/credentials/production.key", "~/.config/fnox/age.txt",
                                        "bin/rails deploy:check", "step 5 (/docs/developer/quickstart)")
    end
  end

  it "names the quickstart's step without guessing the port bin/dev chose" do
    with_root do |root|
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).not_to include("localhost")
    end
  end

  it "sends a fork on to step 5, warning that deploy:check refuses until step 6" do
    with_root do |root|
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).to include("Next: the quickstart's step 5")
      expect(output.string).to match(/deploy:check refuses until step 6 has run bin\/deploy-setup/)
    end
  end

  it "prints its usage for --help and runs nothing" do
    with_root do |root|
      root.join("bin/production-setup").write(Rails.root.join("bin/production-setup").read)
      root.join("bin/production-setup").chmod(0o755)
      root.join("lib").mkpath
      root.join("lib/clean_git_env.rb").write(Rails.root.join("lib/clean_git_env.rb").read)

      printed, = Open3.capture2e({ "BUNDLE_GEMFILE" => Rails.root.join("Gemfile").to_s },
                                 root.join("bin/production-setup").to_s, "--help", chdir: root.to_s)

      expect(printed).to include("Usage: bin/production-setup")
      expect(calls(root)).to be_empty
    end
  end
end
