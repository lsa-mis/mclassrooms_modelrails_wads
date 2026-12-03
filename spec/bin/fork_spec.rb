require "rails_helper"
require "tmpdir"

# `load` defines the class without running it (the $PROGRAM_NAME guard at the
# bottom of the script), matching spec/bin/parallel_rspec_spec.rb. That guard is
# itself asserted in spec/code_smells/template_invariants_spec.rb, because
# without it this very line would run bin/fork against the developer's checkout.
load Rails.root.join("bin/fork")

# Git is exercised for real, never stubbed. Every risk in this script lives in
# the resulting repository state, so `git remote get-url --push upstream` is the
# only assertion that means anything — stubbing `system` would assert that we
# called a string.
RSpec.describe ForkFlow do
  # #789 — `git -C <dir>` LOSES to an inherited GIT_DIR: with one set,
  # `git -C x init` re-initialises $GIT_DIR — flipping core.bare when $GIT_DIR
  # is a worktree gitdir — and `git -C x config` writes $GIT_DIR/config, which
  # for a linked worktree is the SHARED repository config. Git hooks export
  # GIT_DIR (man 5 githooks) and this suite runs under Lefthook, so the
  # fixture's own writes landed in the developer's repository. A nil value
  # deletes the key in the child, restoring `-C` precedence.
  #
  # ForkFlow::CLEAN_GIT_ENV rather than a second copy: the fixture and the script
  # under test must clear the same set, and a constant defined in this describe
  # block would land on Object and collide with template_invariants_spec.rb's.

  # Must end in modelrails_base or TEMPLATE_REMOTE won't match and every remote
  # example passes vacuously against the "no template remote" branch.
  def template_bare_in(workdir) = workdir.join("modelrails_base.git")

  def git(fx, *args, dir: fx.repo)
    # -c user.* so commits work on a machine (or CI runner) with no global git
    # identity configured.
    system(ForkFlow::CLEAN_GIT_ENV,
           "git", "-C", dir.to_s, "-c", "user.email=t@example.com", "-c", "user.name=T",
           *args, out: File::NULL, err: File::NULL) || raise("git #{args.join(' ')} failed")
  end

  def capture_git(fx, *args, dir: fx.repo)
    IO.popen(ForkFlow::CLEAN_GIT_ENV, [ "git", "-C", dir.to_s, *args ], err: File::NULL, &:read).to_s.strip
  end

  # Minimal skeleton rather than a copy of the real template: copying would
  # couple this spec to unrelated template edits. The real files are guarded by
  # template invariants instead.
  def write_skeleton(repo)
    {
      # .env is gitignored in the real template; without this the fixture's own
      # .env writes would dirty the tree and trip the preflight.
      ".gitignore" => ".env\n",
      "CHANGELOG.md" => "# Changelog\n\n## [Unreleased]\n\n### Fixed\n\n- A template fix.\n\n## v2026.10.27\n\n- Template history.\n",
      "config/application.rb" => "module ModelrailsBase\n  class Application < Rails::Application\n  end\nend\n",
      "config/deploy.yml" => "service: modelrails_base\nimage: you/modelrails_base\nenv:\n  clear:\n" \
                             "    # RAILS_HOST: app.yourdomain.com   # required; production refuses to boot without it\n",
      "config/deploy.staging.yml" => "volumes:\n  - \"modelrails_base_staging_storage:/rails/storage\"\n",
      "config/locales/en/brand.en.yml" => %(en:\n  application:\n    name: "ModelRails"\n),
      "config/locales/en/pages.en.yml" => %(en:\n  pages:\n    brand: "ModelRails"\n    address: "support@example.com"\n),
      "public/manifest.webmanifest" => %({"name": "ModelRails"}\n),
      ".github/workflows/docker_build.yml" => "jobs:\n  build:\n    image: modelrails_base:latest\n",
      ".github/workflows/image_scan.yml" => "jobs:\n  scan:\n    image: modelrails_base:latest\n",
      ".github/workflows/hotcell_image_scan.yml" => "jobs:\n  scan:\n    image: modelrails_base-hotcell:scan\n",
      "Dockerfile" => "# docker build -t modelrails_base .\n# docker run -d --name modelrails_base modelrails_base\nFROM ruby\n"
    }.each do |path, content|
      full = repo.join(path)
      FileUtils.mkdir_p(full.dirname)
      full.write(content)
    end
  end

  def build_template_clone(fx)
    system(ForkFlow::CLEAN_GIT_ENV, "git", "init", "--bare", "-q", fx.template_bare.to_s) ||
      raise("bare init failed")
    FileUtils.mkdir_p(fx.repo)
    git(fx, "init", "-q", "-b", "main")
    # bin/fork makes its OWN commits, which do not inherit the `-c user.*` the
    # helper above passes. A CI runner has no global identity, so without a
    # local one those commits fail — the exact way this suite went red on CI
    # while passing on a laptop that derives an identity from the OS account.
    # useConfigOnly keeps the fixture strict so it can never silently depend on
    # the developer's machine again.
    git(fx, "config", "user.useConfigOnly", "true")
    git(fx, "config", "user.email", "fixture@example.com")
    git(fx, "config", "user.name", "Fixture")
    # Git otherwise spawns background gc/maintenance in these throwaway repos.
    # Under the parallel suite that races the after-hook cleanup, which then
    # fails on a lock file that git deleted mid-walk — an intermittent failure
    # attributed to whichever example happened to be running.
    git(fx, "config", "gc.auto", "0")
    git(fx, "config", "maintenance.auto", "false")
    write_skeleton(fx.repo)
    git(fx, "remote", "add", "origin", fx.template_bare.to_s)
    git(fx, "add", "-A")
    git(fx, "commit", "-qm", "template")
  end

  # rm_rf, not remove_entry, which raises on lock files git's maintenance deletes mid-walk.
  def with_fork
    workdir = Pathname.new(Dir.mktmpdir)
    fixture = Struct.new(:workdir, :repo, :template_bare, :printed, :bin_dir, :gh_log)
    fx = fixture.new(workdir, workdir.join("my_app"), template_bare_in(workdir), StringIO.new, workdir.join("bin"), workdir.join("gh.log"))
    build_template_clone(fx)
    expect(capture_git(fx, "config", "--local", "--get", "user.name")).to eq("Fixture"),
      "the fixture repo never received its local git identity, so the GIT_DIR guard proved nothing (#789)."
    yield fx
  ensure
    FileUtils.rm_rf(workdir) if workdir
  end

  # bin/fork runs without the app loaded, so the app's own module must not count as taken here,
  # or a fork named my_app aborts every example that forks a sample my_app.
  before do
    allow(Object).to receive(:const_defined?).and_wrap_original do |original, name, *rest|
      name.to_s != Rails.application.class.module_parent_name && original.call(name, *rest)
    end
  end

  def terminal(typed = "") = StringIO.new(typed).tap { |io| io.define_singleton_method(:tty?) { true } }

  def run_fork(fx, opts = {}, input = StringIO.new)
    flow = described_class.new(opts, root: fx.repo.to_s, input:, output: fx.printed)
    yield flow if block_given?
    silence_stdio { flow.run }
    flow
  end

  def next_steps(fx) = fx.printed.string[/== Next steps ==.*/m] || raise("bin/fork printed no Next steps")

  def with_path(*dirs)
    original = ENV["PATH"]
    ENV["PATH"] = dirs.join(":")
    yield
  ensure
    ENV["PATH"] = original
  end

  def gh_defaults
    {
      "auth status" => "exit 0",
      "api user --jq .login" => "echo me",
      "api user --jq .plan.name" => "echo pro",
      "config get git_protocol -h github.com" => "echo ssh"
    }
  end

  # A fake gh that logs every call and answers by pattern; earlier patterns win.
  def install_fake_gh(fx, cases = {})
    fx.bin_dir.mkpath
    arms = cases.merge(gh_defaults) { |_, given, _| given }.map { |pattern, body| "  #{pattern.gsub(" ", "\\ ")}) #{body} ;;" }
    gh = fx.bin_dir.join("gh")
    gh.write("#!/bin/sh\necho \"$*\" >> #{fx.gh_log}\ncase \"$*\" in\n#{arms.join("\n")}\nesac\n")
    gh.chmod(0o755)
  end

  def gh_calls(fx) = fx.gh_log.exist? ? fx.gh_log.readlines(chomp: true) : []

  def with_fake_gh(fx, &) = with_path(fx.bin_dir.to_s, ENV["PATH"], &)

  # Git subprocesses write to fd 1 directly, past the injected output.
  def silence_stdio
    original = STDOUT.dup
    STDOUT.reopen(File::NULL)
    yield
  ensure
    STDOUT.reopen(original)
    original.close
  end

  before { allow(Kernel).to receive(:exec).and_raise("bin/fork tried to exec, which would replace the rspec worker") }

  before do
    allow(DevPort).to receive_messages(busy?: false, container?: false)
    allow(Codespaces).to receive(:active?).and_return(false)
  end

  # #789: examples run with GIT_DIR pointed at a decoy repo; the decoy's config must not change.
  # The checkout's own config is snapshotted around each example too, with the canary below.
  around do |example|
    decoy = Dir.mktmpdir("fork-spec-git-dir-decoy")
    original_git_dir = ENV["GIT_DIR"]
    git_dir_set = false

    # `begin` opens here, not after the setup: a raise from the containment
    # check, the decoy init or the snapshot read would otherwise leak the
    # mktmpdir. The env restore stays conditional on having actually set it.
    begin
      # realpath on BOTH sides: on macOS Dir.tmpdir is /var/... symlinked to
      # /private/var/..., and a naive start_with? fails open on exactly the
      # platform this repo is developed on.
      tmp_root = Pathname.new(Dir.tmpdir).realpath.to_s
      unless Pathname.new(decoy).realpath.to_s.start_with?(tmp_root)
        raise "refusing to point GIT_DIR at #{decoy} — not under #{tmp_root}"
      end

      # Cleared here too: an ambient GIT_DIR is exactly the condition this
      # guard exists for, and creating the decoy under one would re-initialise
      # the developer's own repository instead.
      system(ForkFlow::CLEAN_GIT_ENV, "git", "init", "-q", decoy, out: File::NULL, err: File::NULL) ||
        raise("decoy init failed")
      decoy_git = File.join(decoy, ".git")
      decoy_config = File.join(decoy_git, "config")
      decoy_before = File.read(decoy_config)
      canary_before = checkout_config_canary

      ENV["GIT_DIR"] = decoy_git
      git_dir_set = true

      example.run

      expect(File.read(decoy_config)).to eq(decoy_before),
        "GIT_DIR decoy repository was written: a git spawn in this file or in " \
        "bin/fork honoured the inherited GIT_DIR instead of its own -C scope. " \
        "In real use that GIT_DIR is the developer's own repository (#789)."
      expect(checkout_config_canary).to eq(canary_before),
        "this spec file changed the git config of the checkout it was running in " \
        "(#789). A git spawn escaped its -C scope — most likely an inherited " \
        "GIT_DIR that some new call site does not clear."
    ensure
      # ENV["X"] = nil deletes the key, which is the right restore when GIT_DIR
      # was unset. `ensure`, not trust in example.run: the restore has to
      # survive this hook's own raise and a SIGINT.
      ENV["GIT_DIR"] = original_git_dir if git_dir_set
      FileUtils.rm_rf(decoy)
    end
  end

  # Reads the checkout's shared git config, limited to the keys the #789 leak wrote.
  def checkout_config_canary
    common_dir = IO.popen(
      ForkFlow::CLEAN_GIT_ENV,
      [ "git", "-C", Rails.root.to_s, "rev-parse", "--path-format=absolute", "--git-common-dir" ],
      err: File::NULL, &:read
    ).to_s.strip
    return "(not a git checkout)" if common_dir.empty?

    IO.popen(
      ForkFlow::CLEAN_GIT_ENV,
      [ "git", "--git-dir=#{common_dir}", "config", "--local", "--get-regexp",
        '^(user\.|core\.bare|gc\.auto|maintenance\.auto|remote\.)' ],
      err: File::NULL, &:read
    ).to_s
  end

  # -------------------------------------------------------------- name safety

  describe "name validation" do
    # A name reaches config/application.rb as a module declaration. The default
    # is the directory name, so `git clone … 5by5 && bin/fork` gets here with no
    # flags — and the result is a committed app that cannot parse.
    it "refuses a name that cannot begin a Ruby constant" do
      with_fork do |fx|
        expect { run_fork(fx, name: "5by5", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "refuses a name whose module would reopen a Ruby core class" do
      with_fork do |fx|
        expect { run_fork(fx, name: "data", yes: true) }.to raise_error(SystemExit)
      end
    end

    # bin/fork is stdlib-only, so Rails and friends are NOT defined in its
    # process — Object.const_defined? cannot see them. Without an explicit
    # denylist, `bin/fork --name rails` writes `module Rails` into
    # config/application.rb and reopens the framework.
    #
    # NOTE: the behavioural examples below cannot prove this on their own —
    # RSpec HAS loaded Rails, so Object.const_defined?("Rails") is true here and
    # they would pass even with no denylist at all. The data assertion is what
    # actually pins the guarantee for the stdlib-only CLI.
    it "denies framework constants a stdlib-only process cannot see" do
      expect(ForkFlow::RESERVED_CONSTANTS)
        .to include("Rails", "ActiveRecord", "ActiveSupport", "ActionController")
    end

    %w[rails active_record action_controller active_support].each do |framework|
      it "refuses #{framework.inspect}, whose module would collide with the framework" do
        with_fork do |fx|
          expect { run_fork(fx, name: framework, yes: true) }.to raise_error(SystemExit)
        end
      end
    end

    # "café" → "caf" is a surprising thing to discover in your module name and
    # your Kamal service name months later.
    it "refuses a name whose non-ASCII characters would be silently dropped" do
      with_fork do |fx|
        expect { run_fork(fx, name: "café", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "refuses a name that reduces to nothing" do
      with_fork do |fx|
        expect { run_fork(fx, name: "___", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "refuses the template's own name" do
      with_fork do |fx|
        expect { run_fork(fx, name: "modelrails_base", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "accepts a name whose module only the app running this suite defines, as bin/fork's own process does" do
      with_fork do |fx|
        stub_const("SampleHost", Module.new)
        allow(Rails.application.class).to receive(:module_parent_name).and_return("SampleHost")

        expect { run_fork(fx, name: "sample_host", yes: true) }.not_to raise_error
        expect(fx.repo.join("config/application.rb").read).to include("module SampleHost")
      end
    end

    it "normalizes punctuation and case into a snake_case name" do
      with_fork do |fx|
        run_fork(fx, name: "My-Great App!", yes: true)

        expect(fx.repo.join("config/application.rb").read).to include("module MyGreatApp")
      end
    end

    # The outcome-level assertion behind the unit checks above: whatever the
    # name derivation produces, the file it lands in must still be Ruby.
    it "leaves config/application.rb parseable as Ruby" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect { RubyVM::AbstractSyntaxTree.parse(fx.repo.join("config/application.rb").read) }
          .not_to raise_error
      end
    end
  end

  # ------------------------------------------------------------------ presets

  describe "preset validation" do
    it "refuses a preset the app would not boot on" do
      with_fork do |fx|
        expect { run_fork(fx, name: "my_app", preset: "open_saas", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "writes the preset to .env" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(fx.repo.join(".env").read).to include("WORKSPACE_ON_SIGNUP=none")
      end
    end

    # config/initializers/tenancy.rb raises at boot when :shared has no slug, so
    # writing the preset alone hands back a .env the app refuses to start on.
    it "writes the required slug alongside the shared preset" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "shared", yes: true)

        env = fx.repo.join(".env").read
        expect(env).to include("WORKSPACE_ON_SIGNUP=shared")
        expect(env).to include("TENANCY_SHARED_WORKSPACE_SLUG=my_app")
      end
    end

    it "says production reads the preset from .fork.yml, not from a variable to set by hand" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "shared", yes: true)

        expect(fx.printed.string).to include("production reads the preset from .fork.yml")
        expect(fx.printed.string).not_to include("production env")
      end
    end
  end

  describe ".env handling" do
    it "preserves unrelated variables verbatim" do
      with_fork do |fx|
        fx.repo.join(".env").write("SECRET_KEY=keep-me\nOTHER=also-keep\n")

        run_fork(fx, name: "my_app", preset: "none", yes: true)

        env = fx.repo.join(".env").read
        expect(env).to include("SECRET_KEY=keep-me")
        expect(env).to include("OTHER=also-keep")
      end
    end

    it "replaces rather than duplicates an existing preset line" do
      with_fork do |fx|
        fx.repo.join(".env").write("WORKSPACE_ON_SIGNUP=personal\n")

        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(fx.repo.join(".env").read.scan(/^WORKSPACE_ON_SIGNUP=/).size).to eq(1)
      end
    end

    it "appends cleanly to a file with no trailing newline" do
      with_fork do |fx|
        fx.repo.join(".env").write("SECRET_KEY=keep-me")

        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(fx.repo.join(".env").read).to include("SECRET_KEY=keep-me\nWORKSPACE_ON_SIGNUP=none")
      end
    end
  end

  # ----------------------------------------------------------- identity rename

  describe "identity rename" do
    it "rewrites every rename target" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("config/application.rb").read).to include("module MyApp")
        expect(fx.repo.join("config/deploy.yml").read).not_to include("modelrails_base")
        expect(fx.repo.join("config/deploy.staging.yml").read).to include("my_app_staging_storage")
        expect(fx.repo.join("config/locales/en/brand.en.yml").read).to include("My App")
        expect(fx.repo.join("public/manifest.webmanifest").read).to include("My App")
        expect(fx.repo.join(".github/workflows/docker_build.yml").read).to include("my_app:")
        expect(fx.repo.join(".github/workflows/hotcell_image_scan.yml").read).to include("my_app-hotcell:")
        expect(fx.repo.join("Dockerfile").read).to include("docker build -t my_app .").and include("--name my_app my_app")
      end
    end

    it "replaces the template support address with an unmistakable placeholder" do
      with_fork do |fx|
        flow = run_fork(fx, name: "my_app", yes: true)

        pages = fx.repo.join("config/locales/en/pages.en.yml").read
        expect(pages).not_to include("support@example.com")
        expect(pages).to include("support@my_app.example")
        expect(flow.todos.join).to include("CI fails until")
      end
    end

    it "writes the given support address into the rename commit" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", support_email: "help@my-app.com", yes: true)

        pages = capture_git(fx, "show", "HEAD:config/locales/en/pages.en.yml")
        expect(pages).to include("help@my-app.com")
        expect(pages).not_to include(".example")
        expect(next_steps(fx)).not_to include("support address")
      end
    end

    it "refuses a placeholder-shaped support address before changing anything" do
      with_fork do |fx|
        [ "help@x.example", "help@example.com", "nope" ].each do |address|
          expect { run_fork(fx, name: "my_app", support_email: address, yes: true) }.to raise_error(SystemExit)
          expect(capture_git(fx, "log", "--oneline").lines.size).to eq(1)
        end
      end
    end

    it "protects the branches after main reaches GitHub, since the rules then refuse a direct push" do
      with_fork do |fx|
        flow = run_fork(fx, name: "my_app", yes: true)

        push = flow.todos.index { |t| t.include?("git push") }
        rules = flow.todos.index { |t| t.include?("bin/branch-rules") }
        expect(rules).to be > push
      end
    end

    # CI's comment gate reads a fork's first PR, so the rename commit has to pass it.
    it "writes a .fork.yml header the comment gate accepts" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(fx.repo.join(".fork.yml").readlines.take_while { |line| line.start_with?("#") }.size).to be <= 2
      end
    end

    it "records provenance that round-trips through safe YAML" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)

        config = YAML.safe_load_file(fx.repo.join(".fork.yml"))
        expect(config).to include("name" => "my_app", "product_name" => "My App", "preset" => "none")
        expect(config["template_baseline"]).to match(/\A[0-9a-f]{40}\z/)
      end
    end

    it "doesn't ask a fork developer to tag the template" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(next_steps(fx)).not_to include("forks/")
      end
    end

    it "doesn't assume main is the branch that reaches GitHub" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)

        expect(next_steps(fx)).not_to include("Once main is on GitHub")
      end
    end

    it "starts the fork's changelog clean, in the rename commit: the template's releases aren't the fork's" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("CHANGELOG.md").read)
          .to eq("# Changelog\n\nAll notable changes to My App are documented here.\n\n## [Unreleased]\n")
        expect(capture_git(fx, "show", "--name-only", "--pretty=", "HEAD")).to include("CHANGELOG.md")
      end
    end

    it "commits the rename as one findable commit" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "log", "-1", "--pretty=%s")).to eq("Rename identity: My App")
      end
    end

    # A fork that deleted a rename target (plenty won't use Kamal) must fail
    # with a sentence BEFORE the remote surgery, not an Errno mid-flight.
    it "aborts before touching remotes when a rename target is missing" do
      with_fork do |fx|
        fx.repo.join("config/deploy.yml").delete

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
        expect(capture_git(fx, "remote")).to eq("origin")
      end
    end
  end

  # ------------------------------------------------------------ remote surgery

  describe "remote surgery" do
    it "converts the template origin into a push-disabled upstream" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "remote", "get-url", "upstream")).to eq(fx.template_bare.to_s)
        expect(capture_git(fx, "remote", "get-url", "--push", "upstream")).to eq("DISABLED")
      end
    end

    # `git remote rename` repoints branch.<name>.remote, so until an origin
    # exists a plain `git pull` would merge the TEMPLATE into the fork's work.
    it "stops the branch tracking the template" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "rev-parse", "--abbrev-ref", "@{u}")).to be_empty
      end
    end

    it "adds the given origin" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", origin: "git@github.com:me/my_app.git", yes: true)

        expect(capture_git(fx, "remote", "get-url", "origin")).to eq("git@github.com:me/my_app.git")
      end
    end

    it "makes the given origin gh's default, since gh would otherwise pick upstream: the template" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", origin: "git@github.com:me/my_app.git", yes: true)

        expect(capture_git(fx, "config", "--get", "remote.origin.gh-resolved")).to eq("base")
        expect(capture_git(fx, "config", "--get", "remote.pushDefault")).to eq("origin")
      end
    end

    it "makes an origin that was already there gh's default too" do
      with_fork do |fx|
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")
        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "config", "--get", "remote.origin.gh-resolved")).to eq("base")
        expect(capture_git(fx, "config", "--get", "remote.pushDefault")).to eq("origin")
      end
    end

    # Anchoring matters: an unanchored pattern matches "me/not_modelrails_base",
    # which would disconnect a user's own repository.
    # A half-configured repo (someone followed the guide partway, or an earlier
    # run died) must be diagnosed BEFORE the first mutation — `remote rename`
    # would fail on the existing name, leaving origin's push URL already
    # disabled and the user stranded mid-surgery.
    it "aborts without mutating when an unexpected upstream already exists" do
      with_fork do |fx|
        git(fx, "remote", "add", "upstream", fx.template_bare.to_s)

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
        expect(capture_git(fx, "remote", "get-url", "--push", "origin")).to eq(fx.template_bare.to_s)
      end
    end

    it "leaves a non-template origin alone" do
      with_fork do |fx|
        git(fx, "remote", "set-url", "origin", "git@github.com:me/not_modelrails_base.git")

        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "remote", "get-url", "origin")).to eq("git@github.com:me/not_modelrails_base.git")
        expect(capture_git(fx, "remote")).not_to include("upstream")
      end
    end
  end

  describe "starting from the template's latest release" do
    def commit_file(fx, path, content, message)
      fx.repo.join(path).write(content)
      git(fx, "add", path)
      git(fx, "commit", "-qm", message)
    end

    def release_on_main(fx, tag)
      commit_file(fx, "release.txt", "#{tag}\n", "Release #{tag}")
      git(fx, "tag", tag)
    end

    def clone_next(fx, unreleased: true)
      git(fx, "push", "-q", "origin", "main", "--tags")
      git(fx, "switch", "-q", "-c", "next")
      commit_file(fx, "unreleased.txt", "next only\n", "Unreleased work") if unreleased
      git(fx, "push", "-q", "-u", "origin", "next")
    end

    def commit_of(fx, ref) = capture_git(fx, "rev-parse", "#{ref}^{commit}")
    def fork_file(fx) = YAML.safe_load_file(fx.repo.join(".fork.yml"))

    it "moves next to the newest release on main, then renames on top of it" do
      with_fork do |fx|
        %w[v2026.11.11 v2026.11.13-2 v2026.11.13-10].each { |tag| release_on_main(fx, tag) }
        clone_next(fx)

        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "rev-parse", "HEAD~1")).to eq(commit_of(fx, "v2026.11.13-10"))
        expect(fx.repo.join("unreleased.txt")).not_to exist
      end
    end

    it "records the release and its commit in .fork.yml" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)

        run_fork(fx, name: "my_app", yes: true)

        expect(fork_file(fx)).to include("template_release" => "v2026.11.13", "template_baseline" => commit_of(fx, "v2026.11.13"))
      end
    end

    it "ignores a v tag that main can't reach" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)
        git(fx, "tag", "v2026.11.20")
        git(fx, "push", "-q", "origin", "--tags")

        run_fork(fx, name: "my_app", yes: true)

        expect(fork_file(fx)["template_release"]).to eq("v2026.11.13")
      end
    end

    it "says so when next is already at the release" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx, unreleased: false)

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).to include("next is already at the template's release v2026.11.13")
        expect(capture_git(fx, "rev-parse", "HEAD~1")).to eq(commit_of(fx, "v2026.11.13"))
      end
    end

    it "keeps next as cloned under --from-next" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)

        run_fork(fx, name: "my_app", from_next: true, yes: true)

        expect(fx.repo.join("unreleased.txt")).to exist
        expect(fork_file(fx)).not_to have_key("template_release")
      end
    end

    it "refuses, before the remote surgery, when next has commits the template doesn't" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)
        commit_file(fx, "mine.txt", "local\n", "My own work")
        before_head = capture_git(fx, "rev-parse", "HEAD")

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(before_head)
        expect(capture_git(fx, "remote")).to eq("origin")
      end
    end

    it "starts from next as cloned, and says so, when main has no release" do
      with_fork do |fx|
        clone_next(fx)

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("unreleased.txt")).to exist
        expect(fx.printed.string).to include("no release tag on origin/main")
      end
    end

    it "uses the releases the clone already knows when the template can't be reached" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)
        git(fx, "remote", "set-url", "origin", fx.workdir.join("gone/modelrails_base.git").to_s)

        run_fork(fx, name: "my_app", yes: true)

        expect(fork_file(fx)["template_release"]).to eq("v2026.11.13")
        expect(fx.printed.string).to include("couldn't reach origin")
      end
    end

    it "leaves next alone when origin is the fork's own repository" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)
        git(fx, "remote", "set-url", "origin", fx.workdir.join("my_own_app.git").to_s)

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("unreleased.txt")).to exist
      end
    end

    it "plans the move without making it under --dry-run" do
      with_fork do |fx|
        release_on_main(fx, "v2026.11.13")
        clone_next(fx)
        before_head = capture_git(fx, "rev-parse", "HEAD")

        run_fork(fx, name: "my_app", dry_run: true, yes: true)

        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(before_head)
        expect(fx.printed.string).to include("would: move next to the template's latest release v2026.11.13")
      end
    end
  end

  # A synced mirror of the template (acme/modelrails_base_mirror) is the
  # template under another name, so TEMPLATE_REMOTE cannot know it. --template
  # names it explicitly; the match is URL equality, never a looser pattern, so
  # the anchoring guarantee above ("me/not_modelrails_base" is left alone) holds.
  describe "--template (a mirror of the template under another name)" do
    def create_mirror_bare(fx)
      mirror = fx.workdir.join("modelrails_base_mirror.git")
      system(ForkFlow::CLEAN_GIT_ENV, "git", "init", "--bare", "-q", mirror.to_s) ||
        raise("mirror bare init failed")
      mirror
    end

    # The GitHub Fork button path: origin is already the product, no upstream
    # yet. bin/fork records the URL; bin/setup adds the remote in every clone.
    it "records the template url in .fork.yml when nothing but origin exists" do
      with_fork do |fx|
        mirror_bare = create_mirror_bare(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

        run_fork(fx, name: "my_app", template: mirror_bare.to_s, yes: true)

        expect(YAML.safe_load_file(fx.repo.join(".fork.yml"))["template_url"]).to eq(mirror_bare.to_s)
        expect(capture_git(fx, "remote")).not_to include("upstream")
      end
    end

    # The clone-the-template path, with the mirror as origin. Equality is
    # .git-insensitive: the remote has the suffix, the flag does not.
    it "converts an origin equal to --template into a push-disabled upstream" do
      with_fork do |fx|
        mirror_bare = create_mirror_bare(fx)
        git(fx, "remote", "set-url", "origin", mirror_bare.to_s)

        run_fork(fx, name: "my_app", template: mirror_bare.to_s.delete_suffix(".git"),
                 origin: "git@github.com:me/my_app.git", yes: true)

        expect(capture_git(fx, "remote", "get-url", "upstream")).to eq(mirror_bare.to_s)
        expect(capture_git(fx, "remote", "get-url", "--push", "upstream")).to eq("DISABLED")
        expect(capture_git(fx, "remote", "get-url", "origin")).to eq("git@github.com:me/my_app.git")
      end
    end

    it "treats an upstream equal to --template as already configured" do
      with_fork do |fx|
        mirror_bare = create_mirror_bare(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")
        git(fx, "remote", "add", "upstream", mirror_bare.to_s)
        git(fx, "remote", "set-url", "--push", "upstream", "DISABLED")

        run_fork(fx, name: "my_app", template: mirror_bare.to_s, yes: true)

        expect(YAML.safe_load_file(fx.repo.join(".fork.yml"))["template_url"]).to eq(mirror_bare.to_s)
        expect(capture_git(fx, "remote", "get-url", "upstream")).to eq(mirror_bare.to_s)
      end
    end

    # Negative control for the design choice: without the flag, a name that
    # merely starts with the template's is still nobody's template.
    it "leaves a suffix-named origin alone when no --template is given" do
      with_fork do |fx|
        git(fx, "remote", "set-url", "origin", "git@github.com:me/modelrails_base_myapp.git")

        run_fork(fx, name: "my_app", yes: true)

        expect(capture_git(fx, "remote", "get-url", "origin")).to eq("git@github.com:me/modelrails_base_myapp.git")
        expect(capture_git(fx, "remote")).not_to include("upstream")
      end
    end
  end

  # Git carries no record of what a fork was forked from; GitHub does. When
  # nothing names the template, bin/fork asks `gh` for origin's parent. The
  # fake gh below answers only for the repo it is asked about, so a wrong
  # owner/repo parse reads as "GitHub has no parent", not as a pass.
  describe "deriving the template from GitHub" do
    def parent_url = "git@github.com:org/modelrails_base_mirror.git"

    def install_parent_gh(fx) = install_fake_gh(fx, "*repos/me/my_app*" => %(echo "#{parent_url}"))

    def fork_config(fx)
      YAML.safe_load_file(fx.repo.join(".fork.yml"))
    end

    def point_origin_at_my_app(fx) = git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

    it "records origin's GitHub parent as the template when gh can answer" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", yes: true) }

        expect(fork_config(fx)["template_url"]).to eq(parent_url)
        expect(capture_git(fx, "remote")).not_to include("upstream")
      end
    end

    it "suggests leaving the fork network when the template came from origin's GitHub parent" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)

        flow = with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", yes: true) }

        expect(flow.todos.join).to include("Leave fork network")
      end
    end

    it "warns that a Fork-button repository starts from next and points to the clone path" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", yes: true) }

        expect(fx.printed.string).to include("origin is a GitHub fork")
        expect(fx.printed.string).to include("starts from next, not the latest release")
        expect(fx.printed.string).to include("/docs/developer/forking#start-a-new-app")
      end
    end

    it "does not call origin a GitHub fork when GitHub reports no parent" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/plain_repo.git")

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", yes: true) }

        expect(fx.printed.string).not_to include("origin is a GitHub fork")
      end
    end

    it "prefers an explicit --template over GitHub's answer" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", template: "git@github.com:org/other.git", yes: true) }

        expect(fork_config(fx)["template_url"]).to eq("git@github.com:org/other.git")
      end
    end

    it "records no template when GitHub reports no parent" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/plain_repo.git")

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", yes: true) }

        expect(fork_config(fx)).not_to have_key("template_url")
      end
    end

    # On the clone path origin IS the template, so its GitHub parent is the
    # template's own parent — recording that would point upstream one hop too
    # far. --origin is the signal for that path; --template names the mirror.
    it "does not ask GitHub on the clone path (--origin given)" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        install_parent_gh(fx)

        with_path(fx.bin_dir.to_s, ENV["PATH"]) { run_fork(fx, name: "my_app", origin: "git@github.com:me/other.git", yes: true) }

        expect(fork_config(fx)).not_to have_key("template_url")
      end
    end

    it "falls back to verify-by-hand when gh is not installed" do
      with_fork do |fx|
        point_origin_at_my_app(fx)
        # A PATH holding nothing but git: gh is absent the way it is on a machine
        # that never installed it, not faked as failing.
        git_binary = ENV["PATH"].split(":").map { |dir| File.join(dir, "git") }.find { |path| File.executable?(path) }
        fx.bin_dir.mkpath
        fx.bin_dir.join("git").make_symlink(git_binary)

        with_path(fx.bin_dir.to_s) { run_fork(fx, name: "my_app", yes: true) }

        expect(fork_config(fx)).not_to have_key("template_url")
        expect(capture_git(fx, "remote")).not_to include("upstream")
      end
    end
  end

  # Pushes to git@github.com:me/my_app.git land in a local bare repo through insteadOf.
  def github_remote_bare(fx) = fx.workdir.join("github_me_my_app.git")

  def remote_next(fx) = capture_git(fx, "--git-dir", github_remote_bare(fx).to_s, "rev-parse", "--verify", "-q", "next", dir: fx.workdir)

  def add_github_remote(fx)
    git(fx, "branch", "-m", "main", "next")
    system(ForkFlow::CLEAN_GIT_ENV, "git", "init", "--bare", "-q", github_remote_bare(fx).to_s) || raise("bare init failed")
    git(fx, "config", "url.#{github_remote_bare(fx)}.insteadOf", "git@github.com:me/my_app.git")
  end

  describe "creating the GitHub repo" do
    it "creates a public repo named after the project, then pushes next to it" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        expect(gh_calls(fx)).to include("repo create me/my_app --public")
        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
        expect(capture_git(fx, "config", "--get", "remote.origin.url")).to eq("git@github.com:me/my_app.git")
      end
    end

    it "never creates a repo under --yes without --github" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        expect(gh_calls(fx).grep(/repo create/)).to be_empty
      end
    end

    it "says how to publish when --yes skipped GitHub" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        expect(fx.printed.string).to match(%r{Not published to GitHub.*bin/fork --github OWNER})
      end
    end

    it "stays quiet about publishing under --no-github" do
      with_fork do |fx|
        add_github_remote(fx)
        run_fork(fx, name: "my_app", github: false, yes: true)

        expect(fx.printed.string).not_to include("Not published")
      end
    end

    it "takes --github OWNER/NAME as the repo name" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)
        git(fx, "config", "url.#{github_remote_bare(fx)}.insteadOf", "git@github.com:org/other.git")

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "org/other", yes: true) }

        expect(gh_calls(fx)).to include("repo create org/other --public")
      end
    end

    it "uses https when gh is set to https" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx, "config get git_protocol -h github.com" => "echo https", "config get git_protocol" => "echo ssh")
        git(fx, "config", "url.#{github_remote_bare(fx)}.insteadOf", "https://github.com/me/my_app.git")

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        expect(capture_git(fx, "config", "--get", "remote.origin.url")).to eq("https://github.com/me/my_app.git")
        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
      end
    end

    it "creates nothing and pushes nothing when gh repo create fails, and keeps the rest of the run" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx, "repo create*" => "echo 'name already exists on this account' >&2; exit 1")

        flow = with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        expect(system(ForkFlow::CLEAN_GIT_ENV, "git", "-C", fx.repo.to_s, "remote", "get-url", "origin", err: File::NULL)).to be(false)
        expect(remote_next(fx)).to be_empty
        expect(flow.todos.join).to match(/--origin \S+ --github/)
        expect(flow.make_it_yours.join).to include("Rewrite marketing copy")
      end
    end

    it "finishes with the rerun it advised after a failed create" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx, "repo create*" => "echo 'name already exists on this account' >&2; exit 1",
                        "api repos/me/my_app/rulesets --jq length" => "echo 0")
        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        with_fake_gh(fx) { run_fork(fx, origin: "git@github.com:me/my_app.git", github: true, yes: true) }

        expect(gh_calls(fx).grep(/repo create/).size).to eq(1)
        expect(capture_git(fx, "config", "--get", "remote.origin.url")).to eq("git@github.com:me/my_app.git")
        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
      end
    end

    it "refuses a resume that names both an origin and a new repo's owner" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)
        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        expect { with_fake_gh(fx) { run_fork(fx, origin: "git@github.com:me/my_app.git", github: "org", yes: true) } }
          .to raise_error(SystemExit)
        expect(gh_calls(fx).grep(/repo create/)).to be_empty
      end
    end

    it "refuses --github from a branch other than next before renaming anything" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)
        git(fx, "branch", "-m", "next", "wip")

        expect { with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) } }
          .to raise_error(SystemExit).and output(/git switch next/).to_stderr
        expect(capture_git(fx, "log", "--oneline").lines.size).to eq(1)
        expect(gh_calls(fx).grep(/repo create/)).to be_empty
      end
    end

    it "warns about the free plan and creates the private repo without rules under --yes" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx, "api user --jq .plan.name" => "echo free")

        flow = with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", visibility: "private", yes: true) }

        expect(gh_calls(fx)).to include("repo create me/my_app --private")
        expect(flow.todos.join).to include("free plan").and include("bin/branch-rules")
      end
    end

    it "goes on when the plan can't be read" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx, "api user --jq .plan.name" => "exit 1")

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", visibility: "private", yes: true) }

        expect(gh_calls(fx)).to include("repo create me/my_app --private")
      end
    end

    it "skips GitHub and prints the manual steps when gh is missing" do
      with_fork do |fx|
        add_github_remote(fx)
        git_binary = ENV["PATH"].split(":").map { |dir| File.join(dir, "git") }.find { |path| File.executable?(path) }
        fx.bin_dir.mkpath
        fx.bin_dir.join("git").make_symlink(git_binary)

        flow = with_path(fx.bin_dir.to_s) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        push = flow.todos.index { |t| t.include?("git push -u origin next") }
        rules = flow.todos.index { |t| t.include?("bin/branch-rules") }
        expect(push).not_to be_nil
        expect(rules).to be > push
      end
    end

    it "asks before creating when interactive, defaulting to yes" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) do
          run_fork(fx, { name: "my_app" }, terminal) do |flow|
            allow(flow).to receive(:offer_setup!).and_return(false)
          end
        end

        expect(gh_calls(fx)).to include("repo create me/my_app --public")
      end
    end

    it "offers the GitHub step when a forked repo has no origin" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)
        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        with_fake_gh(fx) { run_fork(fx, github: "me", yes: true) }

        expect(gh_calls(fx)).to include("repo create me/my_app --public")
        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
      end
    end

    it "prints the GitHub steps under --dry-run without running them" do
      with_fork do |fx|
        add_github_remote(fx)
        install_fake_gh(fx)
        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", dry_run: true, yes: true) }

        expect(gh_calls(fx).grep(/repo create/)).to be_empty
        expect(fx.printed.string).to match(%r{would: create the GitHub repo me/my_app \(public\)})
      end
    end
  end

  describe "protecting the branches" do
    def rules_log(fx) = fx.workdir.join("rules.log")

    def rules_lines(fx) = rules_log(fx).exist? ? rules_log(fx).readlines(chomp: true) : []
    def rules_calls(fx) = rules_lines(fx).grep_v(%r{refs/heads/next})

    # Committed, so the clean-tree preflight still passes; it records what GitHub held when it ran.
    def install_branch_rules(fx)
      rules = fx.repo.join("bin/branch-rules")
      rules.dirname.mkpath
      rules.write("#!/bin/sh\necho \"$*\" >> \"#{rules_log(fx)}\"\ngit ls-remote origin refs/heads/next >> \"#{rules_log(fx)}\"\n")
      rules.chmod(0o755)
      git(fx, "add", "bin/branch-rules")
      git(fx, "commit", "-qm", "branch rules")
    end

    it "applies solo rules after the push" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", yes: true) }

        expect(rules_calls(fx)).to eq([ "--solo" ])
        expect(rules_lines(fx).grep(%r{refs/heads/next}).join).to include(capture_git(fx, "rev-parse", "HEAD"))
      end
    end

    it "applies team rules with --team" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: "me", team: true, yes: true) }

        expect(rules_calls(fx)).to eq([ "" ])
      end
    end

    it "pushes next to an existing origin and then protects it, when asked to with --github" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx, "*repos/me/my_app*" => %(echo "git@github.com:org/modelrails_base_mirror.git"))
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: true, yes: true) }

        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
        expect(rules_calls(fx)).to eq([ "--solo" ])
        expect(gh_calls(fx).grep(/repo create/)).to be_empty
      end
    end

    it "pushes the rename over a Fork-button fork's next past the pre-push protected-branch check" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx, "*repos/me/my_app*" => %(echo "git@github.com:org/modelrails_base_mirror.git"))
        git(fx, "push", "-q", github_remote_bare(fx).to_s, "HEAD:refs/heads/next")
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")
        hook = fx.repo.join(".git/hooks/pre-push")
        hook.write("#!/bin/sh\nexec #{Rails.root.join("bin/protected-branch-check")} \"$1\"\n")
        hook.chmod(0o755)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", github: true, yes: true) }

        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
        expect(rules_calls(fx)).to eq([ "--solo" ])
        expect(next_steps(fx)).not_to include("git push")
      end
    end

    it "leaves an existing origin alone under --yes without --github" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

        flow = with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        expect(remote_next(fx)).to be_empty
        expect(rules_calls(fx)).to be_empty
        push = flow.todos.index { |t| t.include?(ForkFlow::PUSH_NEXT) }
        expect(flow.todos.index { |t| t.include?("bin/branch-rules") }).to be > push
      end
    end

    it "says how to push when --yes skipped an existing origin" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        expect(fx.printed.string).to match(%r{Not pushed to origin.*bin/fork --github$})
      end
    end

    it "pushes and protects a forked repo whose origin has no rules yet, on rerun with --github" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx, "api repos/me/my_app/rulesets --jq length" => "echo 0")
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")
        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        with_fake_gh(fx) { run_fork(fx, github: true, yes: true) }

        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
        expect(rules_calls(fx)).to eq([ "--solo" ])
      end
    end

    it "leaves a forked repo that already has rules alone on rerun" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx, "api repos/me/my_app/rulesets --jq length" => "echo 3")
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")
        with_fake_gh(fx) { run_fork(fx, name: "my_app", yes: true) }

        with_fake_gh(fx) { run_fork(fx, github: true, yes: true) }

        expect(remote_next(fx)).to be_empty
        expect(rules_calls(fx)).to be_empty
      end
    end

    it "pushes to a repo that already exists with --origin URL --github" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)

        with_fake_gh(fx) { run_fork(fx, name: "my_app", origin: "git@github.com:me/my_app.git", github: true, yes: true) }

        expect(gh_calls(fx).grep(/repo create/)).to be_empty
        expect(remote_next(fx)).to eq(capture_git(fx, "rev-parse", "HEAD"))
        expect(rules_calls(fx)).to eq([ "--solo" ])
      end
    end

    it "applies no rules when the push is rejected" do
      with_fork do |fx|
        add_github_remote(fx)
        install_branch_rules(fx)
        install_fake_gh(fx)
        empty_tree = capture_git(fx, "hash-object", "-t", "tree", "/dev/null")
        stray = capture_git(fx, "commit-tree", empty_tree, "-m", "someone else's next")
        git(fx, "push", "-q", github_remote_bare(fx).to_s, "#{stray}:refs/heads/next")
        git(fx, "remote", "set-url", "origin", "git@github.com:me/my_app.git")

        flow = with_fake_gh(fx) { run_fork(fx, name: "my_app", github: true, yes: true) }

        expect(rules_calls(fx)).to be_empty
        push = flow.todos.index { |t| t.include?(ForkFlow::PUSH_NEXT) }
        expect(flow.todos.index { |t| t.include?("bin/branch-rules") }).to be > push
      end
    end
  end

  # ------------------------------------------------------- resumability claims

  describe "re-running" do
    it "reports an already-forked repo without renaming anything again" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        before_head = capture_git(fx, "rev-parse", "HEAD")

        run_fork(fx, yes: true)

        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(before_head)
      end
    end

    it "sets a real support address on a forked repo still carrying the placeholder" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        run_fork(fx, support_email: "help@my-app.com", yes: true)

        expect(capture_git(fx, "log", "-1", "--format=%s")).to eq("Set the support address")
        expect(capture_git(fx, "show", "--name-only", "--format=", "HEAD")).to eq("config/locales/en/pages.en.yml")
        expect(capture_git(fx, "show", "HEAD:config/locales/en/pages.en.yml")).to include("help@my-app.com")
      end
    end

    it "leaves uncommitted edits to pages.en.yml out of the support-address commit" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        before_head = capture_git(fx, "rev-parse", "HEAD")
        pages = fx.repo.join("config/locales/en/pages.en.yml")
        pages.write(pages.read + "    draft: \"half-written copy\"\n")

        flow = run_fork(fx, support_email: "help@my-app.com", yes: true)

        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(before_head)
        expect(pages.read).to include("half-written copy")
        expect(flow.todos.join).to include("support address")
      end
    end

    # The script's headline claim. config/application.rb is the first file
    # written, so deriving "already forked" from the worktree would flip true
    # mid-rename and strand the remaining files forever.
    it "completes a rename that was interrupted partway" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        # Simulate an interruption that renamed application.rb but not deploy.yml.
        fx.repo.join("config/deploy.yml").write("service: modelrails_base\n")
        fx.repo.join(".fork.yml").delete
        git(fx, "add", "-A")
        git(fx, "commit", "-qm", "half-renamed")

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("config/deploy.yml").read).not_to include("modelrails_base")
      end
    end

    # The likeliest interruption of all: files written, commit never made (a
    # Ctrl-C, a machine with no git identity, a failing pre-commit hook). The
    # clean-tree preflight must not then refuse the very repair the header
    # promises — "commit or stash first" would have the user stash their own
    # half-finished rename.
    it "completes a rename whose commit never happened" do
      with_fork do |fx|
        fx.repo.join("config/application.rb").write("module MyApp\nend\n")
        fx.repo.join("config/deploy.yml").write("service: modelrails_base\n")

        expect { run_fork(fx, name: "my_app", yes: true) }.not_to raise_error

        expect(fx.repo.join("config/deploy.yml").read).not_to include("modelrails_base")
        expect(capture_git(fx, "status", "--porcelain")).to be_empty
      end
    end

    it "still refuses when the dirty files are the developer's own work" do
      with_fork do |fx|
        fx.repo.join("app_notes.txt").write("wip")

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "treats a hand-renamed module without provenance as unfinished" do
      with_fork do |fx|
        fx.repo.join("config/application.rb").write("module MyApp\nend\n")
        git(fx, "add", "-A")
        git(fx, "commit", "-qm", "hand rename")

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.repo.join("config/deploy.yml").read).not_to include("modelrails_base")
        expect(fx.repo.join(".fork.yml")).to exist
      end
    end
  end

  describe "preset changes on a forked repo" do
    def fork_with_personal_preset(fx) = run_fork(fx, name: "my_app", preset: "personal", yes: true)

    it "records a changed preset" do
      with_fork do |fx|
        fork_with_personal_preset(fx)
        run_fork(fx, preset: "none", yes: true)

        expect(YAML.safe_load_file(fx.repo.join(".fork.yml"))["preset"]).to eq("none")
        expect(fx.repo.join(".env").read).to include("WORKSPACE_ON_SIGNUP=none")
      end
    end

    # The init path is protected by the clean-tree preflight, but a forked repo
    # deliberately skips that check — so this is where an unscoped `git commit`
    # would sweep a developer's staged work (a secret, a scratch file) into a
    # commit they never intended, with no opt-in flag required.
    it "never commits unrelated staged work" do
      with_fork do |fx|
        fork_with_personal_preset(fx)
        fx.repo.join("scratch_notes.txt").write("do-not-commit")
        git(fx, "add", "scratch_notes.txt")

        run_fork(fx, preset: "none", yes: true)

        expect(capture_git(fx, "show", "--name-only", "--pretty=", "HEAD")).not_to include("scratch_notes.txt")
      end
    end

    # Byte-identical provenance stages nothing, so an unguarded commit aborts.
    it "is a no-op when the preset is unchanged" do
      with_fork do |fx|
        fork_with_personal_preset(fx)
        before_head = capture_git(fx, "rev-parse", "HEAD")

        expect { run_fork(fx, preset: "personal", yes: true) }.not_to raise_error
        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(before_head)
      end
    end
  end

  # ------------------------------------------------------------- verify sweep

  describe "the verify sweep" do
    it "reports no live tokens after a clean rename" do
      with_fork do |fx|
        flow = run_fork(fx, name: "my_app", yes: true)

        expect(flow.step_verify![:live]).to be_blank
      end
    end

    it "leaves nothing of the template in the Dockerfile's usage comment" do
      with_fork do |fx|
        flow = run_fork(fx, name: "my_app", yes: true)

        expect(flow.step_verify!.values.flatten).not_to include("Dockerfile")
      end
    end

    it "flags a live template token left in a fork-owned file" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("config/deploy.yml").write("service: modelrails_base\n")

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify![:live]).to include("config/deploy.yml")
      end
    end

    # A working-tree grep reports thousands of hits from worktrees and build
    # artifacts, burying the handful that matter. git grep searches tracked
    # files only.
    it "ignores untracked artifacts" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        FileUtils.mkdir_p(fx.repo.join("graphify-out"))
        fx.repo.join("graphify-out/graph.json").write(%({"f": "modelrails_base"}))

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify!.values.flatten).not_to include("graphify-out/graph.json")
      end
    end

    # The template documents its own fork seams inside block comments — a CSS
    # /* */ in _brand.css and a multi-line <%# %> in _footer.html.erb. A
    # line-based check can't see those and reports both as rename misses,
    # sending forkers to "fix" prose that is correct.
    it "sees a token inside a CSS block comment" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("config/deploy.yml").write(<<~CSS)
          /* Brand overrides
             Upstream (modelrails_base) ships this empty.
          */
          service: my_app
        CSS

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify![:live]).to be_blank
      end
    end

    it "sees a token inside a multi-line ERB comment" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("config/deploy.yml").write(<<~ERB)
          <%# two logo links are never both present, so screen readers
              never encounter two "ModelRails" links at once. %>
          service: my_app
        ERB

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify![:live]).to be_blank
      end
    end

    # modelrails_ui is a gem this app depends on by name forever. Files whose
    # only match is the library name aren't seam docs and shouldn't be listed.
    it "says nothing about files that merely name the modelrails_ui gem" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("config/deploy.yml").write("service: my_app\n# diverges from modelrails_ui's default\n")

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        triage = flow.step_verify!
        expect(triage[:gem_reference]).to include("config/deploy.yml")
        expect(triage[:live] + triage[:comment]).not_to include("config/deploy.yml")
      end
    end

    it "says nothing about files that only use the template's code namespaces" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join(".rubocop.yml").write("require:\n  - ./lib/rubocop/modelrails\nModelRails/NoDefaultScope:\n  Enabled: true\n")
        fx.repo.join("theme.js").write("window.ModelRails = window.ModelRails || {};\nmodule ModelRails\n")
        git(fx, "add", ".rubocop.yml", "theme.js")

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        triage = flow.step_verify!
        expect(triage[:template_namespace]).to contain_exactly(".rubocop.yml", "theme.js")
        expect(triage[:live] + triage[:comment]).not_to include(".rubocop.yml", "theme.js")
      end
    end

    it "still flags an identity token that shares a line with a namespace" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("theme.js").write(%(window.ModelRails.name = "modelrails_base";\n))
        git(fx, "add", "theme.js")

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify![:live]).to include("theme.js")
      end
    end

    it "classifies a comment-only mention as harmless" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("config/deploy.yml").write("# forked from modelrails_base\nservice: my_app\n")

        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)

        expect(flow.step_verify![:comment]).to include("config/deploy.yml")
      end
    end
  end

  # ------------------------------------------------------------------ dry run

  describe "--dry-run" do
    it "changes nothing at all" do
      with_fork do |fx|
        before_state = [
          capture_git(fx, "rev-parse", "HEAD"),
          capture_git(fx, "status", "--porcelain"),
          capture_git(fx, "remote", "-v"),
          Dir.glob(fx.repo.join("**/*"), File::FNM_DOTMATCH).sort.join("\n")
        ]

        run_fork(fx, name: "my_app", preset: "none", dry_run: true, yes: true)

        after_state = [
          capture_git(fx, "rev-parse", "HEAD"),
          capture_git(fx, "status", "--porcelain"),
          capture_git(fx, "remote", "-v"),
          Dir.glob(fx.repo.join("**/*"), File::FNM_DOTMATCH).sort.join("\n")
        ]
        expect(after_state).to eq(before_state)
      end
    end

    it "runs on a dirty tree without aborting" do
      with_fork do |fx|
        fx.repo.join("uncommitted.txt").write("wip")

        expect { run_fork(fx, name: "my_app", dry_run: true, yes: true) }.not_to raise_error
      end
    end
  end

  # A fake shell: running bundle install and db:prepare inside an example would be absurd.
  describe "offering to start the app" do
    it "replaces bin/fork with the command, in the repo, with the clean git env" do
      with_fork do |fx|
        allow(Kernel).to receive(:exec)

        ForkFlow::Shell.new(root: fx.repo.to_s, dry_run: false, output: fx.printed).exec({ "DEV_OPEN_PATH" => "/x" }, "bin/dev")

        expect(Kernel).to have_received(:exec).with(ForkFlow::CLEAN_GIT_ENV.merge("DEV_OPEN_PATH" => "/x"), "bin/dev", chdir: fx.repo.to_s)
      end
    end

    def build_shell = instance_double(ForkFlow::Shell, run: true, exec: nil)
    def quickstart_env = { "DEV_OPEN_PATH" => "/docs/developer/quickstart" }

    def flow_for(fx, shell, opts, input = terminal)
      described_class.new(opts, root: fx.repo.to_s, input:, output: fx.printed, shell:)
    end

    def answering(fx, shell, typed) = flow_for(fx, shell, { name: "my_app" }, terminal(typed))

    it "offers to start the app once setup succeeded, and execs bin/dev opening the quickstart" do
      with_fork do |fx|
        shell = build_shell

        answering(fx, shell, "\n").offer_start!

        expect(shell).to have_received(:exec).with(quickstart_env, "bin/dev")
      end
    end

    it "says step 1 is done and step 2's setup ran before opening" do
      with_fork do |fx|
        answering(fx, build_shell, "y\n").offer_start!

        expect(fx.printed.string).to include("Step 1 is done and step 2's setup ran; opening the quickstart.")
      end
    end

    it "doesn't start anything when declined" do
      with_fork do |fx|
        shell = build_shell

        answering(fx, shell, "n\n").offer_start!

        expect(shell).not_to have_received(:exec)
        expect(fx.printed.string).not_to include("opening the quickstart")
      end
    end

    it "doesn't offer when setup didn't succeed" do
      with_fork do |fx|
        flow = run_fork(fx, { name: "my_app", github: false }, terminal("\n" * 10)) do |running|
          allow(running).to receive(:offer_setup!).and_return(false)
          allow(running).to receive(:offer_start!)
        end

        expect(flow).not_to have_received(:offer_start!)
      end
    end

    it "offers once setup succeeded, after the summary" do
      with_fork do |fx|
        flow = run_fork(fx, { name: "my_app", github: false }, terminal("\n" * 10)) do |running|
          allow(running).to receive(:offer_setup!).and_return(true)
          allow(running).to receive(:offer_start!) { fx.printed.puts("START OFFER") }
        end

        expect(flow).to have_received(:offer_start!)
        expect(fx.printed.string.index("START OFFER")).to be > fx.printed.string.index("Before you deploy")
      end
    end

    [ { yes: true }, { dry_run: true } ].each do |opts|
      it "doesn't offer under #{opts.keys.first}" do
        with_fork do |fx|
          shell = build_shell
          input = terminal("y\n")

          flow_for(fx, shell, { name: "my_app", **opts }, input).offer_start!

          expect(input.pos).to eq(0)
          expect(shell).not_to have_received(:exec)
        end
      end
    end

    it "doesn't offer without a terminal" do
      with_fork do |fx|
        shell = build_shell
        input = StringIO.new("y\n")

        flow_for(fx, shell, { name: "my_app" }, input).offer_start!

        expect(input.pos).to eq(0)
        expect(shell).not_to have_received(:exec)
      end
    end
  end

  describe "offering bin/setup" do
    def build_shell = instance_double(ForkFlow::Shell, run: true)

    def flow_for(fx, shell, opts, input = terminal)
      described_class.new(opts, root: fx.repo.to_s, input:, output: fx.printed, shell:)
    end

    it "does not offer under --yes, so scripts and orchestrators stay deterministic" do
      with_fork do |fx|
        shell = build_shell

        flow_for(fx, shell, name: "my_app", yes: true).offer_setup!

        expect(shell).not_to have_received(:run)
      end
    end

    it "does not offer when stdin is not a terminal" do
      with_fork do |fx|
        shell = build_shell

        flow_for(fx, shell, { name: "my_app" }, StringIO.new).offer_setup!

        expect(shell).not_to have_received(:run)
      end
    end

    it "does not offer under --dry-run" do
      with_fork do |fx|
        shell = build_shell

        flow_for(fx, shell, name: "my_app", dry_run: true).offer_setup!

        expect(shell).not_to have_received(:run)
      end
    end

    context "when interactive" do
      def answering(fx, shell, typed) = flow_for(fx, shell, { name: "my_app" }, terminal(typed))

      # --skip-server matters: bin/setup ends with `exec bin/dev`, which would
      # replace this process and launch a server nobody asked for.
      it "runs bin/setup without starting the dev server when accepted" do
        with_fork do |fx|
          shell = build_shell

          answering(fx, shell, "\n").offer_setup! # bare Enter takes the default

          expect(shell).to have_received(:run).with("bin/setup", "--skip-server")
        end
      end

      it "does nothing when declined" do
        with_fork do |fx|
          shell = build_shell

          answering(fx, shell, "n\n").offer_setup!

          expect(shell).not_to have_received(:run)
        end
      end

      it "reports success when bin/setup ran and passed" do
        with_fork do |fx|
          expect(answering(fx, build_shell, "y\n").offer_setup!).to be(true)
        end
      end

      it "reports no success when declined" do
        with_fork do |fx|
          expect(answering(fx, build_shell, "n\n").offer_setup!).to be(false)
        end
      end

      it "reports no success when bin/setup fails" do
        with_fork do |fx|
          shell = build_shell
          allow(shell).to receive(:run).and_return(false)

          expect(answering(fx, shell, "y\n").offer_setup!).to be(false)
        end
      end

      # The fork is committed before setup is even offered, so a setup failure
      # must not send anyone back to re-run bin/fork.
      it "reports that the fork itself is already committed when setup fails" do
        with_fork do |fx|
          shell = build_shell
          allow(shell).to receive(:run).and_return(false)

          answering(fx, shell, "y\n").offer_setup!

          expect(fx.printed.string).to match(/already committed/i).and match(/re-run bin\/setup/i)
        end
      end
    end
  end

  describe ForkFlow::GithubRepo do
    it "lists the steps by hand, quietly, when told not to publish" do
      with_fork do |fx|
        todos = []
        github = described_class.new(
          { github: false }, root: fx.repo.to_s, snake: "my_app", branch: "next", origin_present: false, todos:,
          console: ForkFlow::Console.new(input: StringIO.new, output: fx.printed, dry_run: false, yes: true),
          shell: ForkFlow::Shell.new(root: fx.repo.to_s, dry_run: false, output: fx.printed)
        )

        expect(github.publish).to be(false)
        expect(todos.join).to include("git remote add origin git@github.com:YOU/my_app.git")
        expect(fx.printed.string).to be_empty
      end
    end
  end

  describe ForkFlow::Console do
    def console(input, yes: false, dry_run: false) = described_class.new(input:, output: StringIO.new, yes:, dry_run:)

    it "takes the default without asking under --yes" do
      input = terminal("other\n")

      expect(console(input, yes: true).ask("Name?", "my_app")).to eq("my_app")
      expect(input.pos).to eq(0)
    end

    it "still prompts at a terminal under --dry-run, but isn't interactive" do
      dry_run = console(terminal, dry_run: true)

      expect([ dry_run.prompts?, dry_run.interactive? ]).to eq([ true, false ])
    end
  end

  describe ForkFlow::Shell do
    def shell_for(fx, dry_run: false) = described_class.new(root: fx.repo.to_s, dry_run:, output: fx.printed)

    it "clears an inherited GIT_DIR from what it runs" do
      with_fork do |fx|
        inherited = ENV["GIT_DIR"]
        ENV["GIT_DIR"] = fx.workdir.join("elsewhere").to_s

        expect(shell_for(fx).run("sh", "-c", 'test -z "$GIT_DIR"')).to be(true)
      ensure
        ENV["GIT_DIR"] = inherited
      end
    end

    it "runs in the fork's root" do
      with_fork do |fx|
        shell_for(fx).run("sh", "-c", "pwd -P > where.txt")

        expect(fx.repo.join("where.txt").read.strip).to eq(fx.repo.realpath.to_s)
      end
    end

    it "prints a command under --dry-run and runs nothing" do
      with_fork do |fx|
        shell_for(fx, dry_run: true).run!("touch", "made.txt")

        expect(fx.repo.join("made.txt")).not_to exist
        expect(fx.printed.string).to include("$ touch made.txt")
      end
    end
  end

  describe "answering the questions" do
    it "takes the preset from the input it is given" do
      with_fork do |fx|
        run_fork(fx, { name: "my_app", github: false }, terminal("\n2\n")) do |flow|
          allow(flow).to receive(:offer_setup!).and_return(false)
        end

        expect(fx.repo.join(".env").read).to include("WORKSPACE_ON_SIGNUP=shared")
      end
    end

    def fork_config(fx) = YAML.safe_load(fx.repo.join(".fork.yml").read)

    def answer_interactively(fx, typed)
      run_fork(fx, { github: false }, terminal(typed)) do |flow|
        allow(flow).to receive(:offer_setup!).and_return(false)
      end
    end

    it "writes the confirmed display name to the brand, the manifest and .fork.yml" do
      with_fork do |fx|
        run_fork(fx, name: "acmegarden", display_name: "Acme Garden", yes: true)

        expect(fx.repo.join("config/locales/en/brand.en.yml").read).to include(%(name: "Acme Garden"))
        expect(fx.repo.join("public/manifest.webmanifest").read).to include(%("Acme Garden"))
        expect(fork_config(fx)["product_name"]).to eq("Acme Garden")
      end
    end

    it "asks for the display name after the project name, defaulting to the derived title" do
      with_fork do |fx|
        answer_interactively(fx, "acmegarden\n\n\n\n")

        expect(fx.printed.string).to include("Display name? [Acmegarden]")
        expect(fork_config(fx)["product_name"]).to eq("Acmegarden")
      end
    end

    it "asks for the display name at a terminal even when --name is given" do
      with_fork do |fx|
        run_fork(fx, { name: "acmegarden", github: false }, terminal("Acme Garden\n\n\n")) do |flow|
          allow(flow).to receive(:offer_setup!).and_return(false)
        end

        expect(fork_config(fx)["product_name"]).to eq("Acme Garden")
      end
    end

    it "strips whitespace from the display name" do
      with_fork do |fx|
        answer_interactively(fx, "acmegarden\n  Acme Garden  \n\n\n")

        expect(fork_config(fx)["product_name"]).to eq("Acme Garden")
      end
    end

    it "asks again when the display name contains a double quote or backslash" do
      with_fork do |fx|
        answer_interactively(fx, %(acmegarden\nBob "Shop"\nBob Shop\n\n\n))

        expect(fx.printed.string).to include(%(Display name can't contain " or \\))
        expect(fork_config(fx)["product_name"]).to eq("Bob Shop")
      end
    end

    it "refuses a --display-name containing a double quote or backslash" do
      with_fork do |fx|
        expect { run_fork(fx, name: "acmegarden", display_name: %(Bob "Shop"), yes: true) }
          .to raise_error(SystemExit, /Display name can't contain " or \\/)
      end
    end
  end

  describe "the domain" do
    def deploy_yml(fx) = fx.repo.join("config/deploy.yml").read

    it "asks for the domain after the support address and sets RAILS_HOST in the rename commit" do
      with_fork do |fx|
        run_fork(fx, { github: false }, terminal("acmegarden\n\n\nhelp@acme-garden.com\napp.acme-garden.com\n")) do |flow|
          allow(flow).to receive(:offer_setup!).and_return(false)
        end

        support = fx.printed.string.index("Support address")
        domain = fx.printed.string.index("Domain? (where the app will live; blank to set later) []")
        expect(domain).to be > support
        expect(capture_git(fx, "show", "HEAD:config/deploy.yml")).to include("\n    RAILS_HOST: app.acme-garden.com")
        expect(deploy_yml(fx)).not_to include("# RAILS_HOST")
      end
    end

    it "never suggests a domain it would refuse" do
      suggested = ForkFlow::DOMAIN_QUESTION.scan(/[\w.-]+\.[a-z]+/i)

      expect(suggested.select { |host| RequiredProductionConfig::PLACEHOLDER_HOST.match?(host) }).to be_empty
    end

    it "asks again when the answer is not a bare hostname" do
      with_fork do |fx|
        run_fork(fx, { github: false }, terminal("acmegarden\n\n\n\napp.acme-garden.com/login\napp.example.com\napp.acme-garden.com\n")) do |flow|
          allow(flow).to receive(:offer_setup!).and_return(false)
        end

        expect(fx.printed.string).to include(%("app.acme-garden.com/login" has a path, port or space))
          .and include(%("app.example.com" is a placeholder))
        expect(deploy_yml(fx)).to include("    RAILS_HOST: app.acme-garden.com\n")
      end
    end

    it "takes --domain, trimming a scheme, a trailing slash and a trailing dot" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", domain: " https://App.Acme-Garden.com./ ", yes: true)

        expect(deploy_yml(fx)).to include("    RAILS_HOST: app.acme-garden.com\n")
      end
    end

    it "refuses a --domain with a path, port or space, or a placeholder production refuses" do
      with_fork do |fx|
        [ "app.acme-garden.com/login", "app.acme-garden.com:3000", "app acme.com", "app.example.com", "my_app.example" ].each do |domain|
          expect { run_fork(fx, name: "my_app", domain:, yes: true) }.to raise_error(SystemExit, /bin\/fork: .*#{Regexp.escape(domain)}/)
          expect(capture_git(fx, "log", "--oneline").lines.size).to eq(1)
        end
      end
    end

    it "leaves the commented RAILS_HOST line alone when no domain is given" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(deploy_yml(fx)).to include("    # RAILS_HOST: app.yourdomain.com")
      end
    end

    it "says so, and leaves RAILS_HOST to the owner, when deploy.yml no longer has the commented line" do
      with_fork do |fx|
        fx.repo.join("config/deploy.yml").write("service: modelrails_base\nenv:\n  clear:\n    LOG_LEVEL: info\n")
        git(fx, "commit", "-qam", "hand-edited deploy")

        flow = run_fork(fx, name: "my_app", domain: "app.acme-garden.com", yes: true)

        expect(fx.printed.string).to include("config/deploy.yml has no commented RAILS_HOST line")
        expect(flow.todos.join).to include("RAILS_HOST: app.acme-garden.com under env.clear in config/deploy.yml")
        expect(deploy_yml(fx)).not_to include("RAILS_HOST")
      end
    end

    it "sets RAILS_HOST on a forked repo, once" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        run_fork(fx, domain: "app.acme-garden.com", yes: true)
        expect(capture_git(fx, "log", "-1", "--format=%s")).to eq("Set RAILS_HOST to app.acme-garden.com")
        expect(capture_git(fx, "show", "--name-only", "--format=", "HEAD")).to eq("config/deploy.yml")
        head = capture_git(fx, "rev-parse", "HEAD")

        run_fork(fx, domain: "app.acme-garden.com", yes: true)
        expect(capture_git(fx, "rev-parse", "HEAD")).to eq(head)
        expect(fx.printed.string).to include("RAILS_HOST is app.acme-garden.com (already done)")
      end
    end

    it "reports the RAILS_HOST edit under --dry-run without making it" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", domain: "app.acme-garden.com", dry_run: true, yes: true)

        expect(fx.printed.string).to include("[dry-run] would: config/deploy.yml: RAILS_HOST: app.acme-garden.com")
        expect(deploy_yml(fx)).to include("# RAILS_HOST: app.yourdomain.com")
      end
    end

    # bin/fork --domain replaces this line, so a fork's own file no longer has it.
    it "matches the commented line the template's own deploy.yml carries", :template_only do
      expect(Rails.root.join("config/deploy.yml").read).to match(ForkFlow::RAILS_HOST_STUB)
    end
  end

  describe "the ending of a fresh fork" do
    def quickstart = "http://localhost:3000/docs/developer/quickstart"

    def run_with_setup(fx, result = true, &)
      run_fork(fx, { name: "my_app", github: false }, terminal("\n" * 10)) do |flow|
        allow(flow).to receive(:offer_setup!) { fx.printed.puts("SETUP OUTPUT") if result; result }
        allow(flow).to receive(:offer_start!)
      end
    end

    it "prints Next steps after bin/setup's output" do
      with_fork do |fx|
        run_with_setup(fx)

        expect(fx.printed.string.index("Next steps")).to be > fx.printed.string.index("SETUP OUTPUT")
      end
    end

    it "opens Next steps with the quickstart's full URL" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).to match(%r{Next steps ==\n\s*Follow the quickstart: #{quickstart}})
        expect(fx.printed.string).not_to include("deploy-guide")
      end
    end

    it "gives the quickstart on the port bin/dev will choose when 3000 is taken" do
      with_fork do |fx|
        allow(DevPort).to receive(:busy?).with(3000).and_return(true)

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).to include("Follow the quickstart: http://localhost:3001/docs/developer/quickstart")
        expect(fx.printed.string).to include("http://localhost:3001/docs/developer/presets")
      end
    end

    it "names bin/production-setup for step 4, even with --yes" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).to include("Before you deploy: bin/production-setup sets up production's secrets: mail, encryption keys and fnox (quickstart step 4)")
      end
    end

    it "never asks about mail" do
      with_fork do |fx|
        run_with_setup(fx)

        expect(fx.printed.string).not_to include("Set up outbound mail now?")
      end
    end

    it "no longer tells you to run bin/setup when it just ran" do
      with_fork do |fx|
        run_with_setup(fx)

        expect(fx.printed.string).not_to include("bin/setup --skip-server && bin/parallel-rspec")
        expect(fx.printed.string).not_to include("Run bin/setup, then bin/dev")
      end
    end

    it "tells you to run bin/setup, then bin/dev, when setup didn't run" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string.lines.last).to include("Run bin/setup, then bin/dev")
      end
    end

    it "lists copywriting under Make it yours, after the fork's own to-dos" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        output = fx.printed.string

        expect(output.index("Make it yours:")).to be > output.index("  1. ")
        expect(output.index("Rewrite marketing copy")).to be > output.index("Make it yours:")
      end
    end

    it "says what to make yours without calling it fork-owned" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join("README.md").write("# modelrails_base\n")
        system(ForkFlow::CLEAN_GIT_ENV, "git", "-C", fx.repo.to_s, "add", "README.md", exception: true)
        flow = described_class.new({}, root: fx.repo.to_s, output: fx.printed)
        flow.step_verify!

        expect(fx.printed.string[fx.printed.string.index("Make it yours:")..]).to include("_site_mark", "vocabulary.local.yml")
        expect(flow.make_it_yours.join).to include("README.md")
        expect(fx.printed.string + flow.make_it_yours.join).not_to include("fork-owned")
      end
    end

    it "points a skipped preset at the presets page without warning about migrations" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).not_to include("migration, not a config flip")
        expect(fx.printed.string).to include("http://localhost:3000/docs/developer/presets")
      end
    end

    it "keeps Verify's pass line and drops the comment-only file list" do
      with_fork do |fx|
        fx.repo.join("config/notes.yml").write("# forked from modelrails_base\nkey: value\n")
        git(fx, "add", "config/notes.yml")
        git(fx, "commit", "-qm", "add a comment-only mention")

        run_fork(fx, name: "my_app", yes: true)

        expect(fx.printed.string).to include("no live template tokens")
        expect(fx.printed.string).not_to include("comment-only mentions")
      end
    end
  end

  describe "a hand-edited .fork.yml" do
    it "names the file and the fix when it isn't valid YAML" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", yes: true)
        fx.repo.join(".fork.yml").write("name: [unclosed\n")
        git(fx, "commit", "-qam", "break it")

        expect { run_fork(fx, yes: true) }.to raise_error(SystemExit).and output(/\.fork\.yml is not valid YAML.*Fix it by hand/m).to_stderr
      end
    end
  end

  describe "provenance" do
    # .fork.yml is committed and hand-editable, so it will be hand-edited.
    it "reports a corrupt .fork.yml instead of raising Psych internals" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)
        fx.repo.join(".fork.yml").write("preset: [unclosed\n")

        expect { run_fork(fx, preset: "none", yes: true) }.to raise_error(SystemExit)
      end
    end

    it "refuses a hand-edited preset the app would not boot on" do
      with_fork do |fx|
        run_fork(fx, name: "my_app", preset: "none", yes: true)
        fx.repo.join(".fork.yml").write("preset: personl\nname: my_app\n")

        expect { run_fork(fx, preset: "personl", yes: true) }.to raise_error(SystemExit)
      end
    end
  end

  describe "preflight" do
    # A fresh laptop, a container, or a CI runner may have no git identity. The
    # script commits on the user's behalf, so it must say so up front rather
    # than dying on `fatal: empty ident name` after the remote surgery.
    it "refuses, without mutating, when git has no identity configured" do
      with_fork do |fx|
        # Blanked locally, not unset: unsetting falls through to the developer's
        # global identity, so the result would depend on whose machine runs it.
        git(fx, "config", "user.email", "")
        git(fx, "config", "user.name", "")

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
        expect(fx.repo.join("config/application.rb").read).to include("module ModelrailsBase")
        expect(capture_git(fx, "remote")).to eq("origin")
      end
    end

    it "refuses a dirty working tree" do
      with_fork do |fx|
        fx.repo.join("uncommitted.txt").write("wip")

        expect { run_fork(fx, name: "my_app", yes: true) }.to raise_error(SystemExit)
      end
    end
  end
end
