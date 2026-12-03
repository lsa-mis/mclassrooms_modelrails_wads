require "rails_helper"
require "open3"
require "tmpdir"

RSpec.describe "bin/protected-branch-check" do
  def script = Rails.root.join("bin/protected-branch-check").to_s

  def remote_of(repo) = repo.dirname.join("remote.git")

  def commit(repo, name)
    repo.join(name).write("#{name}\n")
    scratch_git(repo, "add", name)
    scratch_git(repo, "commit", "-qm", name)
  end

  def push(repo, *args)
    Open3.capture2e(CleanGitEnv::HASH, "git", *args, chdir: repo.to_s)
  end

  def remote_has?(repo, ref)
    system(CleanGitEnv::HASH, "git", "--git-dir", remote_of(repo).to_s, "rev-parse", "--verify", "-q", ref, out: File::NULL)
  end

  def head(repo) = Open3.capture2(CleanGitEnv::HASH, "git", "rev-parse", "HEAD", chdir: repo.to_s).first.chomp

  def capture_remote_next(repo)
    Open3.capture2(CleanGitEnv::HASH, "git", "--git-dir", remote_of(repo).to_s, "rev-parse", "next").first.chomp
  end

  def with_work_repo
    Dir.mktmpdir do |dir|
      dir = Pathname.new(dir)
      repo = dir.join("work")
      scratch_git(dir, "init", "-q", "--bare", remote_of(repo).to_s)
      scratch_git(dir, "init", "-q", "-b", "next", repo.to_s)
      scratch_git(repo, "remote", "add", "origin", remote_of(repo).to_s)
      hook = repo.join(".git/hooks/pre-push")
      hook.write("#!/bin/sh\nexec #{script} \"$1\"\n")
      hook.chmod(0o755)
      commit(repo, "first")
      yield repo
    end
  end

  def with_repo_whose_origin_has_next
    with_work_repo do |repo|
      push(repo, "push", "-q", "origin", "next")
      commit(repo, "second")
      yield repo
    end
  end

  # Lefthook shows a use_stdin command's stdout and drops its stderr.
  it "prints the refusal on stdout" do
    with_work_repo do |repo|
      line = "refs/heads/next #{"b" * 40} refs/heads/next #{"a" * 40}\n"

      out, err, status = Open3.capture3(CleanGitEnv::HASH, script, "origin", stdin_data: line, chdir: repo.to_s)

      expect(status.exitstatus).to eq(1)
      expect(out).to include("gh pr create --base next")
      expect(err).to be_empty
    end
  end

  it "lets bin/fork's first push create next on a brand-new repository" do
    with_work_repo do |repo|
      _, status = push(repo, "push", "-u", "origin", "next")

      expect(status).to be_success
      expect(remote_has?(repo, "next")).to be(true)
    end
  end

  context "when origin already has next" do
    it "refuses a commit on next, with the way to a pull request" do
      with_repo_whose_origin_has_next do |repo|
        out, status = push(repo, "push", "origin", "next")

        expect(status).not_to be_success
        expect(out).to include("origin's next only takes pull requests", "git branch -f next origin/next", "gh pr create --base next")
        expect(capture_remote_next(repo)).not_to eq(head(repo))
      end
    end

    it "lets bin/fork push a Fork-button fork's next before bin/branch-rules protects it" do
      with_repo_whose_origin_has_next do |repo|
        _, status = push(repo, "-c", "branch-rules.off=next", "push", "-u", "origin", "next")

        expect(status).to be_success
        expect(capture_remote_next(repo)).to eq(head(repo))
      end
    end

    it "lets the emergency hotfix push main once its ruleset is switched off" do
      with_repo_whose_origin_has_next do |repo|
        push(repo, "push", "-q", "origin", "next~1:refs/heads/main")
        scratch_git(repo, "switch", "-q", "-c", "hotfix/sign-in-loop")

        refused, = push(repo, "push", "origin", "hotfix/sign-in-loop:main")
        _, status = push(repo, "-c", "branch-rules.off=main", "push", "origin", "hotfix/sign-in-loop:main")

        expect(refused).to include("origin's main only takes pull requests", "git push -u origin hotfix/sign-in-loop")
        expect(status).to be_success
      end
    end

    it "lets a feature branch through, as bin/release and bin/sync push theirs" do
      with_repo_whose_origin_has_next do |repo|
        scratch_git(repo, "switch", "-q", "-c", "release/2026.11.14")

        _, status = push(repo, "push", "-u", "origin", "release/2026.11.14")

        expect(status).to be_success
      end
    end

    it "lets a tag through" do
      with_repo_whose_origin_has_next do |repo|
        scratch_git(repo, "tag", "v2026.11.14")

        _, status = push(repo, "push", "origin", "v2026.11.14")

        expect(status).to be_success
      end
    end

    it "refuses deleting next" do
      with_repo_whose_origin_has_next do |repo|
        out, status = push(repo, "push", "origin", "--delete", "next")

        expect(status).not_to be_success
        expect(out).to include("origin's next is protected")
        expect(remote_has?(repo, "next")).to be(true)
      end
    end
  end
end
