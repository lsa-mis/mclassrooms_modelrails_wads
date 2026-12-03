# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

load Rails.root.join("bin/encryption-setup")

RSpec.describe EncryptionSetup do
  def with_root
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      root.join("config/credentials").mkpath
      yield root
    end
  end

  def credentials(root)
    ActiveSupport::EncryptedFile.new(content_path: root.join("config/credentials/production.yml.enc"),
                                     key_path: root.join("config/credentials/production.key"),
                                     env_key: "UNUSED_IN_SPEC", raise_if_missing_key: true)
  end

  def credentials_with(root, text)
    root.join("config/credentials/production.key").write(SecureRandom.hex(16))
    credentials(root).write(text)
  end

  def encrypted(root) = root.join("config/credentials/production.yml.enc")
  def stored(root) = YAML.safe_load(credentials(root).read)
  def run_setup(root, output, env: {}, dry_run: false) = described_class.new(root: root.to_s, env:, output:, dry_run:).run

  it "writes all three keys when they're missing, keeping the rest of the file" do
    with_root do |root|
      credentials_with(root, "# comment kept\nsecret_key_base: abc\n")

      status = run_setup(root, StringIO.new)

      keys = stored(root).fetch("active_record_encryption")
      expect(status).to eq(0)
      expect(keys.keys).to eq(%w[primary_key deterministic_key key_derivation_salt])
      expect(keys.values).to all(match(/\A[A-Za-z0-9]{32}\z/))
      expect(stored(root).fetch("secret_key_base")).to eq("abc")
      expect(credentials(root).read).to start_with("# comment kept\n")
    end
  end

  it "leaves existing keys alone" do
    with_root do |root|
      credentials_with(root, "active_record_encryption:\n  primary_key: a\n  deterministic_key: b\n  key_derivation_salt: c\n")
      before = encrypted(root).binread
      output = StringIO.new

      status = run_setup(root, output)

      expect(status).to eq(0)
      expect(encrypted(root).binread).to eq(before)
      expect(output.string).to include("already")
    end
  end

  it "refuses to complete a partial section" do
    with_root do |root|
      credentials_with(root, "active_record_encryption:\n  primary_key: a\n")
      before = encrypted(root).binread
      output = StringIO.new

      status = run_setup(root, output)

      expect(status).to eq(1)
      expect(encrypted(root).binread).to eq(before)
      expect(output.string).to include("what-production-credentials-hold")
    end
  end

  it "leaves what to commit to bin/production-setup's summary when it runs inside it" do
    with_root do |root|
      credentials_with(root, "secret_key_base: abc\n")
      output = StringIO.new

      status = run_setup(root, output, env: { "PRODUCTION_SETUP" => "1" })

      expect(status).to eq(0)
      expect(output.string).to include("Added the personal-data encryption keys")
      expect(output.string).not_to include("Commit")
    end
  end

  it "says what to commit when it runs on its own" do
    with_root do |root|
      credentials_with(root, "secret_key_base: abc\n")
      output = StringIO.new

      run_setup(root, output)

      expect(output.string).to include("Commit it; production.key stays out of git.")
    end
  end

  it "never prints a key" do
    with_root do |root|
      credentials_with(root, "secret_key_base: abc\n")
      output = StringIO.new

      run_setup(root, output)

      stored(root).fetch("active_record_encryption").each_value { |key| expect(output.string).not_to include(key) }
    end
  end

  it "refuses without production credentials and points at bin/mail-setup" do
    with_root do |root|
      output = StringIO.new

      status = run_setup(root, output)

      expect(status).to eq(1)
      expect(output.string).to include("bin/mail-setup")
    end
  end

  it "refuses when RAILS_MASTER_KEY in the shell can't read the file" do
    with_root do |root|
      credentials_with(root, "secret_key_base: abc\n")
      output = StringIO.new

      status = run_setup(root, output, env: { "RAILS_MASTER_KEY" => SecureRandom.hex(16) })

      expect(status).to eq(1)
      expect(output.string).to include("unset RAILS_MASTER_KEY")
      expect(stored(root)).not_to have_key("active_record_encryption")
    end
  end

  it "changes nothing under --dry-run" do
    with_root do |root|
      credentials_with(root, "secret_key_base: abc\n")
      before = encrypted(root).binread

      status = run_setup(root, StringIO.new, dry_run: true)

      expect(status).to eq(0)
      expect(encrypted(root).binread).to eq(before)
    end
  end
end
