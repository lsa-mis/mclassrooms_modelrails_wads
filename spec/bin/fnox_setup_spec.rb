# frozen_string_literal: true

require "rails_helper"
require "tmpdir"

load Rails.root.join("bin/fnox-setup")

RSpec.describe FnoxSetup do
  def production_key = "fake-production-key-0001"
  def staging_key = "fake-staging-key-0002"

  def with_sandbox
    Dir.mktmpdir do |dir|
      tmp = Pathname.new(dir)
      %w[root home bin store].each { |name| tmp.join(name).mkpath }
      app_root(tmp).join("config/credentials").mkpath
      yield tmp
    end
  end

  def app_root(tmp) = tmp.join("root")
  def home(tmp) = tmp.join("home")
  def identity(tmp) = home(tmp).join(".config/fnox/age.txt")
  def fnox_toml(tmp) = app_root(tmp).join("fnox.toml")
  def calls(tmp) = tmp.join("calls.log").exist? ? tmp.join("calls.log").read : ""

  def stub(tmp, name, body)
    tmp.join("bin", name).write("#!/bin/sh\n#{body}\n")
    tmp.join("bin", name).chmod(0o755)
  end

  def install_tools(tmp)
    log = tmp.join("calls.log")
    store = tmp.join("store")
    stub(tmp, "age-keygen", <<~SH)
      echo "age-keygen $*" >> #{log}
      if [ "$1" = "-y" ]; then
        [ "$(cat "$2")" = "VALID-IDENTITY" ] || { echo "malformed" >&2; exit 1; }
        echo age1stubrecipient
      elif [ "$1" = "-o" ]; then
        echo VALID-IDENTITY > "$2"
        echo "Public key: age1stubrecipient" >&2
      fi
    SH
    stub(tmp, "fnox", <<~SH)
      profile=default
      if [ "$1" = "--profile" ]; then profile=$2; shift 2; fi
      echo "fnox $*" >> #{log}
      case "$1" in
        set) for a in "$@"; do [ "$prev" = "--profile" ] && profile=$a; prev=$a; done
             cat > #{store}/$profile ;;
        get) [ -f #{store}/$profile ] && tr -d '\\n' < #{store}/$profile || exit 1 ;;
      esac
    SH
  end

  def existing_identity(tmp)
    identity(tmp).dirname.mkpath
    identity(tmp).write("VALID-IDENTITY\n")
  end

  def keys(tmp, staging: false)
    app_root(tmp).join("config/credentials/production.key").write("#{production_key}\n")
    app_root(tmp).join("config/credentials/staging.key").write("#{staging_key}\n") if staging
  end

  def run_setup(tmp, output, dry_run: false, path: "#{tmp.join('bin')}:/usr/bin:/bin", env: {})
    described_class.new(root: app_root(tmp).to_s, home: home(tmp).to_s, env: { "PATH" => path }.merge(env), output:, dry_run:).run
  end

  it "ends with what to commit and back up when run on its own" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      output = StringIO.new

      run_setup(tmp, output)

      expect(output.string).to include("Commit fnox.toml")
    end
  end

  it "treats an empty PRODUCTION_SETUP as unset, as bin/mail-setup does" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      output = StringIO.new

      run_setup(tmp, output, env: { "PRODUCTION_SETUP" => "" })

      expect(output.string).to include("Commit fnox.toml")
    end
  end

  it "leaves the ending to bin/production-setup when run inside it" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      output = StringIO.new

      status = run_setup(tmp, output, env: { "PRODUCTION_SETUP" => "1" })

      expect(status).to eq(0)
      expect(output.string).not_to include("Commit fnox.toml")
      expect(output.string).to include("Stored production's RAILS_MASTER_KEY in fnox")
    end
  end

  it "refuses without production.key and points at bin/mail-setup" do
    with_sandbox do |tmp|
      install_tools(tmp)
      output = StringIO.new

      status = run_setup(tmp, output)

      expect(status).to eq(1)
      expect(output.string).to include("bin/mail-setup")
    end
  end

  it "refuses when fnox or age-keygen isn't installed and points at mise install" do
    with_sandbox do |tmp|
      keys(tmp)
      output = StringIO.new

      status = run_setup(tmp, output, path: "/usr/bin:/bin")

      expect(status).to eq(1)
      expect(output.string).to include("mise install")
    end
  end

  it "reuses an existing identity and never rewrites it" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      before = [ identity(tmp).read, identity(tmp).mtime ]

      status = run_setup(tmp, StringIO.new)

      expect(status).to eq(0)
      expect([ identity(tmp).read, identity(tmp).mtime ]).to eq(before)
      expect(calls(tmp)).to include("age-keygen -y #{identity(tmp)}")
      expect(calls(tmp)).not_to include("age-keygen -o")
    end
  end

  it "stops without touching an identity age-keygen can't read" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      identity(tmp).dirname.mkpath
      identity(tmp).write("NOT-AN-IDENTITY\n")

      status = run_setup(tmp, StringIO.new)

      expect(status).to eq(1)
      expect(identity(tmp).read).to eq("NOT-AN-IDENTITY\n")
      expect(fnox_toml(tmp)).not_to exist
    end
  end

  it "creates an identity with mode 0600 when there is none" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      output = StringIO.new

      status = run_setup(tmp, output)

      expect(status).to eq(0)
      expect(identity(tmp).read).to eq("VALID-IDENTITY\n")
      expect(identity(tmp).stat.mode & 0o777).to eq(0o600)
      expect(output.string).to include("password manager")
    end
  end

  it "names the age file by its path, never as an identity, which is the app's own word" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      output = StringIO.new

      statuses = [ run_setup(tmp, output, dry_run: true), run_setup(tmp, output), run_setup(tmp, output) ]

      expect(statuses).to eq([ 0, 0, 0 ])
      expect(output.string).to include("Would create ~/.config/fnox/age.txt", "Created ~/.config/fnox/age.txt",
                                       "Using ~/.config/fnox/age.txt")
      expect(output.string).not_to match(/identity/i)
    end
  end

  it "writes fnox.toml with both providers holding the recipient" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)

      run_setup(tmp, StringIO.new)

      expect(fnox_toml(tmp).read).to include("[providers.age-production]", "[providers.age-staging]")
      expect(fnox_toml(tmp).read.scan("age1stubrecipient").size).to eq(2)
    end
  end

  it "leaves a fnox.toml it already completed alone on a second run" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      run_setup(tmp, StringIO.new)
      before = fnox_toml(tmp).read
      File.write(tmp.join("calls.log"), "")

      status = run_setup(tmp, StringIO.new)

      expect(status).to eq(0)
      expect(fnox_toml(tmp).read).to eq(before)
      expect(calls(tmp)).not_to include("fnox set")
    end
  end

  it "never rewrites a fnox.toml it doesn't recognize, and prints the block to add" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      fnox_toml(tmp).write("[providers.vault]\ntype = \"1password\"\n")
      output = StringIO.new

      status = run_setup(tmp, output)

      expect(status).to eq(1)
      expect(fnox_toml(tmp).read).to eq("[providers.vault]\ntype = \"1password\"\n")
      expect(output.string).to include("[providers.age-production]", "age1stubrecipient")
    end
  end

  it "stores production's key by stdin, never on the command line" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)

      run_setup(tmp, StringIO.new)

      expect(calls(tmp)).to include("fnox set RAILS_MASTER_KEY --provider age-production")
      expect(calls(tmp)).not_to include(production_key)
      expect(tmp.join("store/default").read.strip).to eq(production_key)
    end
  end

  it "stores staging's key under the staging profile only when staging.key exists" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      run_setup(tmp, StringIO.new)
      expect(calls(tmp)).not_to include("age-staging")

      keys(tmp, staging: true)
      run_setup(tmp, StringIO.new)

      expect(calls(tmp)).to include("fnox set RAILS_MASTER_KEY --provider age-staging --profile staging")
      expect(tmp.join("store/staging").read.strip).to eq(staging_key)
    end
  end

  it "never prints a key or the identity" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp, staging: true)
      output = StringIO.new

      run_setup(tmp, output)

      expect(output.string).not_to include(production_key, staging_key, "VALID-IDENTITY")
    end
  end

  it "stops when fnox gives back a different value, printing neither" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      existing_identity(tmp)
      stub(tmp, "fnox", 'case "$*" in *get*) echo something-else ;; esac')
      output = StringIO.new

      status = run_setup(tmp, output)

      expect(status).to eq(1)
      expect(output.string).to include("fnox check --all")
      expect(output.string).not_to include(production_key, "something-else")
    end
  end

  it "changes nothing under --dry-run" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)

      status = run_setup(tmp, StringIO.new, dry_run: true)

      expect(status).to eq(0)
      expect(identity(tmp)).not_to exist
      expect(fnox_toml(tmp)).not_to exist
      expect(calls(tmp)).not_to include("fnox set")
    end
  end

  it "changes nothing under --dry-run when fnox.toml exists but the identity doesn't yet" do
    with_sandbox do |tmp|
      install_tools(tmp)
      keys(tmp)
      fnox_toml(tmp).write("[providers.vault]\ntype = \"1password\"\n")

      status = run_setup(tmp, StringIO.new, dry_run: true)

      expect(status).to eq(0)
      expect(fnox_toml(tmp).read).to eq("[providers.vault]\ntype = \"1password\"\n")
      expect(identity(tmp)).not_to exist
    end
  end
end
