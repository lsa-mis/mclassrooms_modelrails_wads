# frozen_string_literal: true

require "rails_helper"
require "tmpdir"
require "open3"
require "erb"

load Rails.root.join("bin/deploy-setup")

RSpec.describe DeploySetup do
  def template_deploy_yml = file_fixture("template_deploy.yml").read

  # A fork has already run bin/deploy-setup on its own file, so these start from the template's.
  it "starts from an exact copy of the template's config/deploy.yml", :template_only do
    expect(template_deploy_yml).to eq(Rails.root.join("config/deploy.yml").read),
      "copy config/deploy.yml over spec/fixtures/files/template_deploy.yml"
  end

  def with_sandbox
    Dir.mktmpdir do |dir|
      tmp = Pathname.new(dir)
      %w[root/bin root/config stubs].each { |name| tmp.join(name).mkpath }
      tmp.join("root/config/deploy.yml").write(template_deploy_yml)
      stub(tmp, "ssh", 'echo "ssh $*" >> LOG; echo x86_64')
      stub(tmp, "fnox", 'echo "fnox $* <$(cat)>" >> LOG')
      stub(tmp, "gh", "echo PRIVATE")
      stub_rails(tmp, exit_code: 0)
      yield tmp
    end
  end

  def root(tmp) = tmp.join("root")
  def deploy_yml(tmp) = root(tmp).join("config/deploy.yml").read
  def calls(tmp) = tmp.join("stub_calls.log").exist? ? tmp.join("stub_calls.log").read : ""

  def stub(tmp, name, body)
    tmp.join("stubs", name).write("#!/bin/sh\n#{body.gsub('LOG', tmp.join('stub_calls.log').to_s)}\n")
    tmp.join("stubs", name).chmod(0o755)
  end

  def unstub(tmp, name) = tmp.join("stubs", name).delete

  def stub_rails(tmp, exit_code:)
    root(tmp).join("bin/rails").write("#!/bin/sh\necho \"rails $*\" >> #{tmp.join('stub_calls.log')}\nexit #{exit_code}\n")
    root(tmp).join("bin/rails").chmod(0o755)
  end

  def run_setup(tmp, *answers, output: StringIO.new)
    env = { "PATH" => "#{tmp.join('stubs')}:/usr/bin:/bin" }
    described_class.new(root: root(tmp).to_s, env:, input: StringIO.new(answers.map { "#{it}\n" }.join), output:).run
  end

  def deploy(tmp, kamal_host: "deploy-host.invalid")
    previous = ENV.fetch("KAMAL_HOST", nil)
    ENV["KAMAL_HOST"] = kamal_host
    YAML.safe_load(ERB.new(deploy_yml(tmp)).result)
  ensure
    ENV["KAMAL_HOST"] = previous
  end

  it "writes the server, arch, proxy and domain, and the file still parses" do
    with_sandbox do |tmp|
      status = run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com")

      expect(status).to eq(0)
      expect(deploy(tmp).dig("servers", "web", "hosts")).to eq([ "203.0.113.10" ])
      expect(deploy(tmp).dig("builder", "arch")).to eq("amd64")
      expect(deploy(tmp)["proxy"]).to eq("ssl" => true, "host" => "app.example.com")
      expect(deploy(tmp).dig("env", "clear", "RAILS_HOST")).to eq("app.example.com")
      expect(deploy(tmp)).not_to have_key("ssh")
      expect(calls(tmp)).to include(" root@203.0.113.10 uname -m")
    end
  end

  it "asks its questions in order, with each default in brackets" do
    with_sandbox do |tmp|
      output = StringIO.new

      run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", output:)

      expect(output.string.lines.filter_map { it[/\A[A-Z][^?\n]*\?(?= )/] }).to eq([
        "Server address?",
        "Keep the server address out of the repository (in fnox)?",
        "SSH user?",
        "Does something in front of the server handle HTTPS (another web server or a tunnel)?",
        "Domain?"
      ])
    end
  end

  it "runs bin/rails deploy:check last and exits with its status" do
    with_sandbox do |tmp|
      stub_rails(tmp, exit_code: 1)

      status = run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com")

      expect(status).to eq(1)
      expect(calls(tmp).lines.last).to eq("rails deploy:check\n")
    end
  end

  describe "keeping the server out of the repository" do
    it "defaults to yes on a public repository and stores the address with fnox" do
      with_sandbox do |tmp|
        stub(tmp, "gh", "echo PUBLIC")
        root(tmp).join("fnox.toml").write("")
        output = StringIO.new

        run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", output:)

        expect(output.string).to include("(in fnox)? (Y/n)")
        expect(calls(tmp)).to include("fnox set KAMAL_HOST --provider age-production <203.0.113.10>")
        expect(deploy_yml(tmp)).to include(%(      - <%= ENV.fetch("KAMAL_HOST") { `fnox get KAMAL_HOST 2>/dev/null`[/\\S+/] || "deploy-host.invalid" } %>\n))
        expect(deploy_yml(tmp)).not_to include("203.0.113.10")
        expect(deploy(tmp, kamal_host: "203.0.113.10").dig("servers", "web", "hosts")).to eq([ "203.0.113.10" ])
      end
    end

    it "defaults to no on a private repository" do
      with_sandbox do |tmp|
        output = StringIO.new

        run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", output:)

        expect(output.string).to include("(in fnox)? (y/N)")
        expect(calls(tmp)).not_to include("fnox set")
      end
    end

    it "defaults to yes when gh can't say" do
      with_sandbox do |tmp|
        unstub(tmp, "gh")
        output = StringIO.new

        run_setup(tmp, "203.0.113.10", "n", "", "", "app.example.com", output:)

        expect(output.string).to include("(in fnox)? (Y/n)")
      end
    end

    it "stops before writing anything when fnox isn't there" do
      with_sandbox do |tmp|
        unstub(tmp, "fnox")
        before = deploy_yml(tmp)
        output = StringIO.new

        status = run_setup(tmp, "203.0.113.10", "y", "", "", "app.example.com", output:)

        expect(status).to eq(1)
        expect(output.string).to include("Run bin/fnox-setup first")
        expect(deploy_yml(tmp)).to eq(before)
        expect(calls(tmp)).not_to include("deploy:check")
      end
    end

    it "stops before writing anything when fnox can't store it" do
      with_sandbox do |tmp|
        stub(tmp, "fnox", "exit 1")
        before = deploy_yml(tmp)
        output = StringIO.new

        status = run_setup(tmp, "203.0.113.10", "y", "", "", "app.example.com", output:)

        expect(status).to eq(1)
        expect(output.string).to include("bin/fnox-setup")
        expect(deploy_yml(tmp)).to eq(before)
      end
    end
  end

  describe "arch" do
    it "reads arm64 from an aarch64 server" do
      with_sandbox do |tmp|
        stub(tmp, "ssh", "echo aarch64")

        run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com")

        expect(deploy(tmp).dig("builder", "arch")).to eq("arm64")
      end
    end

    it "asks, defaulting to the current arch, when ssh can't reach the server" do
      with_sandbox do |tmp|
        stub(tmp, "ssh", "exit 255")
        output = StringIO.new

        run_setup(tmp, "203.0.113.10", "", "", "arm64", "", "app.example.com", output:)

        expect(output.string).to include("Server arch, amd64 or arm64? [amd64]")
        expect(deploy(tmp).dig("builder", "arch")).to eq("arm64")
      end
    end
  end

  it "uncomments ssh: with the user when it isn't root, and connects as that user" do
    with_sandbox do |tmp|
      run_setup(tmp, "203.0.113.10", "", "deploy", "", "app.example.com")

      expect(deploy(tmp)["ssh"]).to eq("user" => "deploy")
      expect(calls(tmp)).to include(" deploy@203.0.113.10 uname -m")
    end
  end

  it "runs kamal-proxy without SSL on the ports given when something in front handles HTTPS" do
    with_sandbox do |tmp|
      output = StringIO.new

      run_setup(tmp, "203.0.113.10", "", "", "y", "", "9443", "app.example.com", output:)

      expect(output.string).to include("HTTP port kamal-proxy listens on? [8080]")
      expect(deploy(tmp)["proxy"]).to eq("ssl" => false, "host" => "app.example.com",
                                         "run" => { "http_port" => 8080, "https_port" => 9443 })
    end
  end

  it "offers RAILS_HOST as the domain when it is already set" do
    with_sandbox do |tmp|
      root(tmp).join("config/deploy.yml").write(deploy_yml(tmp).sub("    # RAILS_HOST: app.yourdomain.com", "    RAILS_HOST: shop.example.com #"))
      output = StringIO.new

      run_setup(tmp, "203.0.113.10", "", "", "", "", output:)

      expect(output.string).to include("Domain? [shop.example.com]")
      expect(deploy(tmp)["proxy"]).to eq("ssl" => true, "host" => "shop.example.com")
    end
  end

  describe "the shared preset" do
    it "asks for the owner's email and turns off creating more workspaces" do
      with_sandbox do |tmp|
        root(tmp).join(".fork.yml").write("preset: shared\nname: acme\n")

        run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", "owner@example.com")

        expect(deploy(tmp).dig("env", "clear")).to include("TENANCY_OWNER_EMAIL" => "owner@example.com",
                                                           "TENANCY_WORKSPACE_CREATION" => "disabled")
      end
    end

    it "asks nothing about owners on the personal preset" do
      with_sandbox do |tmp|
        root(tmp).join(".fork.yml").write("preset: personal\nname: acme\n")
        output = StringIO.new

        run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", output:)

        expect(output.string).not_to include("Owner")
        expect(deploy(tmp).dig("env", "clear")).not_to have_key("TENANCY_OWNER_EMAIL")
      end
    end
  end

  it "offers what it wrote as the defaults the next time, and rewrites in place" do
    with_sandbox do |tmp|
      root(tmp).join(".fork.yml").write("preset: shared\nname: acme\n")
      run_setup(tmp, "203.0.113.10", "", "deploy", "y", "8081", "8444", "app.example.com", "owner@example.com")
      first = deploy_yml(tmp)
      output = StringIO.new

      run_setup(tmp, "", "", "", "", "", "", "", "", output:)

      expect(output.string).to include("Server address? [203.0.113.10]", "SSH user? [deploy]", "(another web server or a tunnel)? (Y/n)",
                                       "[8081]", "[8444]", "Domain? [app.example.com]", "[owner@example.com]")
      expect(deploy_yml(tmp)).to eq(first)
    end
  end

  it "names what it couldn't change, and where to set it by hand, rather than guessing" do
    with_sandbox do |tmp|
      root(tmp).join("config/deploy.yml").write(deploy_yml(tmp).sub(/^# proxy:\n#   ssl: true\n#   host: app.example.com\n/, ""))
      output = StringIO.new

      status = run_setup(tmp, "203.0.113.10", "", "", "", "app.example.com", output:)

      expect(status).to eq(0)
      expect(output.string).to include("Couldn't find proxy: in config/deploy.yml", "set it by hand")
      expect(deploy(tmp).dig("servers", "web", "hosts")).to eq([ "203.0.113.10" ])
    end
  end

  it "prints its usage for --help and changes nothing" do
    with_sandbox do |tmp|
      root(tmp).join("bin/deploy-setup").write(Rails.root.join("bin/deploy-setup").read)
      root(tmp).join("bin/deploy-setup").chmod(0o755)
      root(tmp).join("lib").mkpath
      root(tmp).join("lib/fork_config.rb").write(Rails.root.join("lib/fork_config.rb").read)
      before = deploy_yml(tmp)

      printed, = Open3.capture2e(root(tmp).join("bin/deploy-setup").to_s, "--help", chdir: root(tmp).to_s)

      expect(printed).to include("Usage: bin/deploy-setup")
      expect(deploy_yml(tmp)).to eq(before)
      expect(calls(tmp)).to be_empty
    end
  end
end
