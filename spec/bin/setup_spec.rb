require "rails_helper"
require "open3"
require "tmpdir"

# Runs the real bin/setup in a throwaway fork clone; bundle and bin/rails are fakes that log their calls.
RSpec.describe "bin/setup" do
  def template_url = "git@github.com:someone/modelrails_base.git"

  def calls_log(app) = app.dirname.join("calls.log")

  def git(app, *args) = system(CleanGitEnv::HASH, "git", "-C", app.to_s, *args, exception: true)
  def git_value(app, *args) = IO.popen(CleanGitEnv::HASH, [ "git", "-C", app.to_s, *args ], err: File::NULL, &:read).strip

  def fake(path, logged_as, calls)
    path.dirname.mkpath
    path.write("#!/bin/sh\necho \"#{logged_as} $*\" >> \"#{calls}\"\n")
    path.chmod(0o755)
  end

  def with_clone(fork_yml)
    Dir.mktmpdir do |dir|
      app = Pathname.new(dir).join("my_app")
      app.join("lib").mkpath
      fake(app.join("bin/rails"), "rails", calls_log(app))
      fake(app.dirname.join("path/bundle"), "bundle", calls_log(app))
      FileUtils.cp(Rails.root.join("bin/setup"), app.join("bin/setup"))
      %w[clean_git_env.rb fork_config.rb].each { |file| FileUtils.cp(Rails.root.join("lib", file), app.join("lib", file)) }
      app.join(".fork.yml").write(fork_yml) if fork_yml
      git(app, "init", "-q")
      yield app
    end
  end

  def with_fork_clone(&)
    with_clone("name: my_app\npreset: shared\ntemplate_url: #{template_url}\n", &)
  end

  def run_setup(app)
    env = CleanGitEnv::HASH.merge("PATH" => "#{app.dirname.join('path')}:#{ENV.fetch('PATH')}")
    Open3.capture2e(env, RbConfig.ruby, app.join("bin/setup").to_s, "--skip-server")
  end

  def logged(app) = calls_log(app).exist? ? calls_log(app).read : ""

  context "in a fork's clone" do
    it "adds the template as an upstream it can't push to" do
      with_fork_clone do |app|
        run_setup(app)

        expect(git_value(app, "remote", "get-url", "upstream")).to eq(template_url)
        expect(git_value(app, "remote", "get-url", "--push", "upstream")).to eq("DISABLED")
      end
    end

    it "turns on the merge driver that keeps fork-owned files the fork's" do
      with_fork_clone do |app|
        run_setup(app)

        expect(git_value(app, "config", "merge.ours.driver")).to eq("true")
      end
    end

    it "writes the recorded preset, and the shared preset's slug, to .env" do
      with_fork_clone do |app|
        run_setup(app)

        expect(app.join(".env").read).to include("WORKSPACE_ON_SIGNUP=shared\n", "TENANCY_SHARED_WORKSPACE_SLUG=my_app\n")
      end
    end

    it "keeps a preset .env already sets, and the rest of the file" do
      with_fork_clone do |app|
        app.join(".env").write("SECRET_KEY=keep-me\nWORKSPACE_ON_SIGNUP=personal\n")

        run_setup(app)

        expect(app.join(".env").read).to eq("SECRET_KEY=keep-me\nWORKSPACE_ON_SIGNUP=personal\n")
      end
    end
  end

  it "refuses a preset the app would refuse to boot on" do
    with_clone("name: my_app\npreset: solo\n") do |app|
      output, status = run_setup(app)

      expect(status).not_to be_success
      expect(output).to include('unknown preset "solo"')
    end
  end

  it "names the file when .fork.yml isn't valid YAML" do
    with_clone("name: [unclosed\n") do |app|
      output, status = run_setup(app)

      expect(status).not_to be_success
      expect(output).to include("bin/setup: .fork.yml is not valid YAML")
    end
  end

  it "installs the git hooks and prepares the database in any clone" do
    with_clone(nil) do |app|
      run_setup(app)

      expect(logged(app)).to include("bundle exec lefthook install", "rails db:prepare")
    end
  end

  it "clears temp files before preparing the database, so the seed's mail survives" do
    with_clone(nil) do |app|
      run_setup(app)

      expect(logged(app).index("rails log:clear tmp:clear")).to be < logged(app).index("rails db:prepare")
    end
  end

  # assets:clobber also deletes the Tailwind build, and --skip-server never reaches bin/dev to rebuild it.
  it "rebuilds the stylesheet after clearing precompiled assets, so system specs render styled" do
    with_clone(nil) do |app|
      run_setup(app)

      expect(logged(app).index("rails tailwindcss:build")).to be > logged(app).index("rails assets:clobber")
    end
  end

  it "does no fork setup in the template's own clone" do
    with_clone(nil) do |app|
      run_setup(app)

      expect(app.join(".env")).not_to exist
      expect(git_value(app, "config", "merge.ours.driver")).to be_empty
    end
  end
end
