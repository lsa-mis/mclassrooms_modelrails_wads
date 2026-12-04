require "rails_helper"
require "tmpdir"

load Rails.root.join("bin/sync")

RSpec.describe TemplateSync do
  def author_identity
    { "GIT_AUTHOR_NAME" => "T", "GIT_AUTHOR_EMAIL" => "t@example.com",
      "GIT_COMMITTER_NAME" => "T", "GIT_COMMITTER_EMAIL" => "t@example.com" }
  end

  def fork_changelog = "# Changelog\n\n## [Unreleased]\n\n## v2026.10.29\n\n### Added\n\n- Our own feature.\n"

  around do |example|
    saved = author_identity.keys.to_h { |k| [ k, ENV.fetch(k, nil) ] }
    ENV.update(author_identity)
    example.run
  ensure
    saved.each { |k, v| v.nil? ? ENV.delete(k) : ENV[k] = v }
  end

  def with_repos
    Dir.mktmpdir do |dir|
      workdir = Pathname.new(dir)
      yield Struct.new(:workdir, :template, :template_origin, :fork_origin, :app, :bin, :log)
                  .new(workdir, workdir.join("template"), workdir.join("template.git"), workdir.join("fork.git"),
                       workdir.join("app"), workdir.join("bin"), workdir.join("gh.log"))
    end
  end

  def git(dir, *args)
    out = IO.popen(TemplateSync::CLEAN_GIT_ENV, [ "git", "-C", dir.to_s, *args ], err: [ :child, :out ], &:read)
    raise "git #{args.join(' ')} failed: #{out}" unless $?.success?

    out.strip
  end

  def template_release(repos, name, file: "app.rb", content: "#{name}\n", line: "- Template change in #{name}.")
    repos.template.join(file).write(content)
    changelog = repos.template.join("CHANGELOG.md").read
    repos.template.join("CHANGELOG.md").write(changelog.sub("## [Unreleased]\n", "## [Unreleased]\n\n## v#{name}\n\n### Fixed\n\n#{line}\n"))
    git(repos.template, "commit", "-q", "-am", "release #{name}")
    git(repos.template, "tag", "v#{name}")
    git(repos.template, "push", "-q", "origin", "HEAD:main", "v#{name}")
  end

  # The fork starts from the template's first commit, with its own changelog and .fork.yml on next.
  def setup_repos(repos)
    git(repos.workdir, "init", "-q", "--bare", "-b", "main", repos.template_origin.to_s)
    git(repos.workdir, "init", "-q", "--bare", "-b", "main", repos.fork_origin.to_s)
    git(repos.workdir, "init", "-q", "-b", "main", repos.template.to_s)
    git(repos.template, "remote", "add", "origin", repos.template_origin.to_s)
    repos.template.join("app.rb").write("base\n")
    repos.template.join("CHANGELOG.md").write("# Changelog\n\n## [Unreleased]\n\n## v2026.10.01\n\n- Template history.\n")
    git(repos.template, "add", "app.rb", "CHANGELOG.md")
    git(repos.template, "commit", "-q", "-m", "base")
    git(repos.template, "push", "-q", "origin", "HEAD:main")

    git(repos.workdir, "clone", "-q", repos.template_origin.to_s, repos.app.to_s)
    git(repos.app, "remote", "rename", "origin", "upstream")
    git(repos.app, "remote", "set-url", "upstream", "https://github.com/me/template.git")
    git(repos.app, "config", "url.#{repos.template_origin}.insteadOf", "https://github.com/me/template.git")
    git(repos.app, "remote", "add", "origin", "git@github.com:me/app.git")
    git(repos.app, "config", "url.#{repos.fork_origin}.insteadOf", "git@github.com:me/app.git")
    git(repos.app, "switch", "-q", "-c", "next")
    repos.app.join("CHANGELOG.md").write(fork_changelog)
    repos.app.join(".fork.yml").write({ "template_url" => "https://github.com/me/template.git" }.to_yaml)
    git(repos.app, "add", "CHANGELOG.md", ".fork.yml")
    git(repos.app, "commit", "-q", "-m", "fork")
    git(repos.app, "push", "-q", "origin", "next")
  end

  def install_fake_gh(repos)
    repos.bin.mkpath
    FileUtils.touch(repos.log)
    repos.bin.join("gh").write(<<~SH)
      #!/bin/sh
      echo "CALL $*" >> "#{repos.log}"
      case "$*" in "pr create"*) cat > /dev/null; echo "https://github.com/me/app/pull/7" ;; esac
    SH
    repos.bin.join("gh").chmod(0o755)
  end

  # Returns what the sync printed.
  def run_sync(repos)
    original_path = ENV["PATH"]
    original_stdout = $stdout
    install_fake_gh(repos)
    ENV["PATH"] = "#{repos.bin}:#{original_path}"
    $stdout = StringIO.new
    printed = $stdout
    described_class.new(root: repos.app.to_s).run
    printed.string
  ensure
    $stdout = original_stdout
    ENV["PATH"] = original_path
  end

  def calls(repos) = repos.log.read
  def pushed(repos, path) = git(repos.app, "show", "origin/sync/template-v2026.10.31:#{path}")

  def with_conflicting_repos
    with_repos do |repos|
      setup_repos(repos)
      repos.app.join("app.rb").write("ours\n")
      git(repos.app, "commit", "-q", "-am", "our app.rb")
      git(repos.app, "push", "-q", "origin", "next")
      template_release(repos, "2026.10.31")
      yield repos
    end
  end

  it "brings in the template's new releases, keeping the fork's changelog and linking each in a changelog.d fragment" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")
      template_release(repos, "2026.10.31")

      run_sync(repos)
      git(repos.app, "fetch", "-q", "origin")

      expect(pushed(repos, "app.rb")).to eq("2026.10.31")
      expect(pushed(repos, "CHANGELOG.md")).to eq(fork_changelog.chomp)
      expect(pushed(repos, "changelog.d/template-v2026.10.31.md")).to eq(<<~MD.chomp)
        ### Changed

        - Brings in the template's release [v2026.10.30](https://github.com/me/template/releases/tag/v2026.10.30).
        - Brings in the template's release [v2026.10.31](https://github.com/me/template/releases/tag/v2026.10.31).
      MD
      repos.workdir.join("fragment.md").write(pushed(repos, "changelog.d/template-v2026.10.31.md") + "\n")
      lint, linted = Open3.capture2e("bundle", "exec", "mdl", repos.workdir.join("fragment.md").to_s, chdir: Rails.root.to_s)
      expect(linted).to be_success, lint
      expect(git(repos.app, "rev-list", "--parents", "-1", "origin/sync/template-v2026.10.31").split.size).to eq(3)
      expect(calls(repos)).to include("CALL pr create --base next --head sync/template-v2026.10.31")
      expect(calls(repos)).to include("CALL pr merge https://github.com/me/app/pull/7 --auto --merge")
    end
  end

  it "points gh at the fork, as bin/setup does, for a clone set up before setup did" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")

      run_sync(repos)

      expect(git(repos.app, "config", "remote.origin.gh-resolved")).to eq("base")
      expect(git(repos.app, "config", "remote.pushDefault")).to eq("origin")
    end
  end

  it "lists only the releases next doesn't have yet" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")
      run_sync(repos)
      git(repos.app, "fetch", "-q", "origin")
      git(repos.app, "switch", "-q", "next")
      git(repos.app, "merge", "-q", "--ff-only", "origin/sync/template-v2026.10.30")
      git(repos.app, "push", "-q", "origin", "next")
      template_release(repos, "2026.10.31")

      run_sync(repos)
      git(repos.app, "fetch", "-q", "origin")

      added = pushed(repos, "changelog.d/template-v2026.10.31.md").lines.grep(/^-/)
      expect(added).to contain_exactly(a_string_including("release [v2026.10.31]"))
    end
  end

  it "says so and changes nothing when next already has the template's latest release" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")
      git(repos.app, "fetch", "-q", "upstream")
      git(repos.app, "merge", "-q", "--no-edit", "-X", "ours", "upstream/main")
      git(repos.app, "push", "-q", "origin", "next")

      printed = run_sync(repos)

      expect(printed).to include("next already has v2026.10.30, the template's latest release.")
      expect(printed).not_to include("released yet")
      expect(git(repos.app, "ls-remote", "--heads", "origin")).not_to include("sync/")
      expect(calls(repos)).to be_empty
    end
  end

  it "counts the template's unreleased changes when next already has its latest release" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")
      git(repos.app, "fetch", "-q", "upstream")
      git(repos.app, "merge", "-q", "--no-edit", "-X", "ours", "upstream/main")
      git(repos.app, "push", "-q", "origin", "next")
      repos.template.join("app.rb").write("unreleased\n")
      git(repos.template, "commit", "-q", "-am", "unreleased work")
      git(repos.template, "push", "-q", "origin", "HEAD:next")

      printed = run_sync(repos)

      expect(printed).to include("next already has v2026.10.30, the template's latest release.\n" \
                                 "The template has 1 change since then that isn't released yet; it arrives with its next release.")
      expect(git(repos.app, "ls-remote", "--heads", "origin")).not_to include("sync/")
    end
  end

  context "when the merge conflicts" do
    it "stops with the fork's changelog already fixed, and names the files to resolve" do
      with_conflicting_repos do |repos|
        expect { run_sync(repos) }.to raise_error(TemplateSync::Error, /app\.rb.*bin\/sync again/m)

        expect(repos.app.join("changelog.d/template-v2026.10.31.md").read).to include("- Brings in the template's release [v2026.10.31]")
        expect(repos.app.join("CHANGELOG.md").read).to eq(fork_changelog)
        expect(git(repos.app, "diff", "--name-only", "--diff-filter=U")).to eq("app.rb")
        expect(calls(repos)).to be_empty
      end
    end

    it "finishes when run again once they're resolved" do
      with_conflicting_repos do |repos|
        expect { run_sync(repos) }.to raise_error(TemplateSync::Error)
        repos.app.join("app.rb").write("resolved\n")
        git(repos.app, "add", "app.rb")

        run_sync(repos)
        git(repos.app, "fetch", "-q", "origin")

        expect(pushed(repos, "app.rb")).to eq("resolved")
        expect(pushed(repos, "changelog.d/template-v2026.10.31.md")).to include("- Brings in the template's release [v2026.10.31]")
        expect(calls(repos)).to include("CALL pr create --base next --head sync/template-v2026.10.31")
      end
    end

    it "won't finish while a conflict is unresolved" do
      with_conflicting_repos do |repos|
        expect { run_sync(repos) }.to raise_error(TemplateSync::Error)

        expect { run_sync(repos) }.to raise_error(TemplateSync::Error, /still conflicted: app\.rb/)
        expect(calls(repos)).to be_empty
      end
    end
  end

  it "starts over after an aborted merge, reusing the branch it left behind" do
    with_repos do |repos|
      setup_repos(repos)
      repos.app.join("app.rb").write("ours\n")
      git(repos.app, "commit", "-q", "-am", "our app.rb")
      git(repos.app, "push", "-q", "origin", "next")
      template_release(repos, "2026.10.31")
      expect { run_sync(repos) }.to raise_error(TemplateSync::Error)
      git(repos.app, "merge", "--abort")
      git(repos.app, "switch", "-q", "next")

      expect { run_sync(repos) }.to raise_error(TemplateSync::Error, /app\.rb/)
    end
  end

  it "stops when the sync branch is already on origin, since its PR brings that release in" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.31")
      run_sync(repos)
      git(repos.app, "switch", "-q", "next")

      expect { run_sync(repos) }.to raise_error(TemplateSync::Error, %r{sync/template-v2026\.10\.31 is already on origin})
    end
  end

  it "refuses outside a fork" do
    with_repos do |repos|
      setup_repos(repos)
      git(repos.app, "rm", "-q", ".fork.yml")
      git(repos.app, "commit", "-q", "-m", "not a fork")

      expect { run_sync(repos) }.to raise_error(TemplateSync::Error, /no \.fork\.yml/)
    end
  end

  it "refuses with uncommitted changes, which a merge could tangle" do
    with_repos do |repos|
      setup_repos(repos)
      template_release(repos, "2026.10.30")
      repos.app.join("CHANGELOG.md").write("edited")

      expect { run_sync(repos) }.to raise_error(TemplateSync::Error, /uncommitted changes/)
    end
  end
end
