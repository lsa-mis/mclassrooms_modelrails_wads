require "rails_helper"
require "tmpdir"

load Rails.root.join("bin/branch-rules")

RSpec.describe BranchRules do
  def install_fake_gh(workdir, log:, existing_rulesets:, next_exists:, main_exists:, refuse:)
    bin = workdir.join("bin").tap(&:mkpath)
    bin.join("rulesets.json").write(JSON.dump(existing_rulesets))
    bin.join("gh").write(<<~SH)
      #!/bin/sh
      echo "CALL $*" >> "#{log}"
      case "$*" in *"--input -"*) echo "BODY $(cat)" >> "#{log}" ;; esac
      case "$*" in
        *"refs/heads/next"*"sha="*) echo '{}' ;;
        *"git/ref/heads/next"*) #{next_exists ? 'echo "def456"' : 'echo "Not Found (HTTP 404)" >&2; exit 1'} ;;
        *"git/ref/heads/main"*) #{main_exists ? 'echo "abc123"' : 'echo "Not Found (HTTP 404)" >&2; exit 1'} ;;
        *"-X POST repos/me/app/rulesets --input -"*) #{refuse ? "echo '#{refuse}' >&2; exit 1" : "echo '{}'"} ;;
        *"api repos/me/app/rulesets") cat "#{bin.join('rulesets.json')}" ;;
        *) echo '{}' ;;
      esac
    SH
    bin.join("gh").chmod(0o755)
    bin
  end

  # Runs the script against a fake gh and returns what it did: the run's result,
  # what it printed, whether it exited early, and the gh calls it made.
  def run_rules(root: Rails.root, existing_rulesets: [], next_exists: false, main_exists: true, refuse: nil, **opts)
    original = ENV["PATH"]
    Dir.mktmpdir do |dir|
      workdir = Pathname.new(dir)
      log = workdir.join("gh.log")
      bin = install_fake_gh(workdir, log:, existing_rulesets:, next_exists:, main_exists:, refuse:)
      ENV["PATH"] = "#{bin}:#{original}"
      $stdout = StringIO.new
      $stderr = StringIO.new
      result = nil
      exit_status = nil
      begin
        result = described_class.new({ repo: "me/app" }.merge(opts), root: root).run
      rescue SystemExit => e
        exit_status = e.status
      end
      calls = log.exist? ? log.readlines(chomp: true) : []
      Struct.new(:result, :output, :errors, :exit_status, :calls).new(result, $stdout.string, $stderr.string, exit_status, calls)
    ensure
      $stdout = STDOUT
      $stderr = STDERR
      ENV["PATH"] = original
    end
  end

  def writes(run) = run.calls.grep(/\ACALL api -X/)

  def posted_rulesets(run)
    run.calls.each_cons(2).filter_map { |call, body| JSON.parse(body.delete_prefix("BODY ")) if call.include?("rulesets") && body.start_with?("BODY") }
  end

  def approvals(ruleset)
    ruleset["rules"].find { |r| r["type"] == "pull_request" }.dig("parameters", "required_approving_review_count")
  end

  describe "the repository it protects" do
    def with_checkout
      Dir.mktmpdir do |dir|
        checkout = Pathname.new(dir)
        system(CleanGitEnv::HASH, "git", "-C", checkout.to_s, "init", "-q", exception: true)
        yield checkout
      end
    end

    def remote(checkout, name, url) = system(CleanGitEnv::HASH, "git", "-C", checkout.to_s, "remote", "add", name, url, exception: true)

    it "is origin's, not upstream's, which gh would pick" do
      with_checkout do |checkout|
        remote(checkout, "origin", "git@github.com:me/app.git")
        remote(checkout, "upstream", "git@github.com:me/template.git")

        run = run_rules(repo: nil, root: checkout)

        expect(run.output).to include("== Branch rules for me/app")
        expect(run.calls.join("\n")).not_to include("me/template")
      end
    end

    it "stops without touching GitHub when origin isn't a GitHub repository" do
      with_checkout do |checkout|
        remote(checkout, "upstream", "git@github.com:me/template.git")

        run = run_rules(repo: nil, root: checkout)

        expect(run.exit_status).not_to be_nil
        expect(run.errors).to match(/--repo OWNER\/NAME/)
        expect(run.calls).to be_empty
      end
    end
  end

  it "applies the main, next and release rulesets with one approval required" do
    run = run_rules

    expect(posted_rulesets(run).map { |r| r["name"] }).to contain_exactly("main", "next", "release")
    expect(posted_rulesets(run).map { |r| approvals(r) }).to all(eq(1))
  end

  it "requires no approval under --solo, since GitHub refuses a self-approval" do
    run = run_rules(solo: true)

    expect(posted_rulesets(run).map { |r| approvals(r) }).to all(eq(0))
  end

  it "gives no actor a bypass, which would let an admin's merge skip every rule" do
    run = run_rules

    expect(posted_rulesets(run).map { |r| r["bypass_actors"] }).to all(eq([]))
  end

  it "creates next from main's head when the repository has none" do
    run = run_rules

    expect(writes(run)).to include("CALL api -X POST repos/me/app/git/refs -f ref=refs/heads/next -f sha=abc123")
  end

  context "when a Fork-button fork has next and no main" do
    it "creates main from next's head" do
      run = run_rules(next_exists: true, main_exists: false)

      expect(writes(run)).to include("CALL api -X POST repos/me/app/git/refs -f ref=refs/heads/main -f sha=def456")
    end

    it "writes nothing under --dry-run" do
      run = run_rules(next_exists: true, main_exists: false, dry_run: true)

      expect(writes(run)).to be_empty
    end
  end

  context "when the repository has neither branch" do
    it "stops and says to push first" do
      run = run_rules(main_exists: false)

      expect(run.exit_status).not_to be_nil
      expect(writes(run)).to be_empty
    end
  end

  context "when next already exists" do
    it "leaves it alone" do
      run = run_rules(next_exists: true)

      expect(writes(run).grep(/git\/refs/)).to be_empty
    end
  end

  it "makes next the default branch, deletes merged branches and allows auto-merge" do
    run = run_rules

    expect(writes(run)).to include("CALL api -X PATCH repos/me/app -f default_branch=next -F delete_branch_on_merge=true -F allow_merge_commit=true -F allow_auto_merge=true")
  end

  context "when a ruleset of the same name exists" do
    it "updates it in place rather than adding a second" do
      run = run_rules(existing_rulesets: [ { "id" => 7, "name" => "next" } ])

      expect(writes(run).grep(/rulesets/)).to include("CALL api -X PUT repos/me/app/rulesets/7 --input -")
      expect(writes(run).grep(/-X POST repos\/me\/app\/rulesets/).size).to eq(2)
    end
  end

  context "when the repository has a ruleset this script does not own" do
    it "names it so its rules can be reconciled by hand" do
      run = run_rules(existing_rulesets: [ { "id" => 9, "name" => "main protection" } ])

      expect(run.output).to include("main protection")
    end
  end

  context "when GitHub refuses a ruleset, as on a private repository without a paid plan" do
    it "reports the refusal and fails the run" do
      run = run_rules(refuse: "Upgrade to GitHub Pro or make this repository public to enable this feature. (HTTP 403)")

      expect(run.result).to be(false)
      expect(run.output).to include("Upgrade to GitHub Pro")
    end
  end

  it "succeeds when every step applies" do
    expect(run_rules.result).to be(true)
  end

  it "writes nothing under --dry-run" do
    run = run_rules(dry_run: true)

    expect(writes(run)).to be_empty
  end
end
