require "rails_helper"
require "io/console"
require "io/wait"
require "open3"
require "pty"
require "tmpdir"

load Rails.root.join("bin/mail-setup")

RSpec.describe MailSetup do
  describe MailSetup::CredentialsText do
    def login = { user_name: "u", password: "p" }

    def parsed(text) = YAML.unsafe_load(text)

    it "appends a block and keeps other keys and comments" do
      after = described_class.with_login("# keep\nsecret_key_base: abc\n", **login)

      expect(after).to include("# keep\n")
      expect(parsed(after)).to eq("secret_key_base" => "abc", "smtp" => { "user_name" => "u", "password" => "p" })
    end

    it "replaces only the smtp block, leaving smtp_broadcast alone" do
      before = "smtp:\n  user_name: old\n  password: old\nsmtp_broadcast:\n  password: other\n# tail\nz: 1\n"

      after = described_class.with_login(before, **login)

      expect(parsed(after).keys).to eq(%w[smtp smtp_broadcast z])
      expect(parsed(after).dig("smtp", "user_name")).to eq("u")
      expect(parsed(after).dig("smtp_broadcast", "password")).to eq("other")
      expect(after).to include("# tail\n")
    end

    it "replaces an inline smtp value" do
      after = described_class.with_login("smtp: {user_name: a, password: b}\nz: 1\n", **login)

      expect(parsed(after)).to eq("smtp" => { "user_name" => "u", "password" => "p" }, "z" => 1)
    end

    it "doesn't duplicate the block on a second run" do
      once = described_class.with_login("z: 1\n", **login)

      expect(described_class.with_login(once, **login)).to eq(once)
    end

    it "starts the block on its own line when the text has no final newline" do
      expect(parsed(described_class.with_login("z: 1", **login)).keys).to eq(%w[z smtp])
    end

    [ "abc #def", "*anchor", "yes", "12345", "{a: 1}", "!ruby/object:Object {}", "x\": y", "ünï" ].each do |value|
      it "round-trips #{value.inspect} exactly" do
        after = described_class.with_login("z: 1\n", user_name: value, password: value)

        expect(parsed(after)["smtp"]).to eq("user_name" => value, "password" => value)
      end
    end

    it "accepts a correct edit" do
      before = "a: 1\n"

      expect(described_class.safe_edit?(before, described_class.with_login(before, **login), **login)).to be(true)
    end

    it "accepts a correct edit of a file with an alias and a date" do
      before = "base: &b\n  a: 1\ncopy: *b\nwhen: 2026-01-01\n"

      expect(described_class.safe_edit?(before, described_class.with_login(before, **login), **login)).to be(true)
    end

    it "refuses an edit that changed another key" do
      expect(described_class.safe_edit?("a: 1\n", %(a: 2\nsmtp:\n  user_name: "u"\n  password: "p"\n), **login)).to be(false)
    end

    it "refuses an edit that changed the value" do
      after = %(a: 1\nsmtp:\n  user_name: "u"\n  password: p #q\n)

      expect(described_class.safe_edit?("a: 1\n", after, user_name: "u", password: "p #q")).to be(false)
    end

    it "refuses text that doesn't parse" do
      expect(described_class.safe_edit?("a: 1\n", "a: b: c\n", **login)).to be(false)
    end
  end

  describe MailSetup::DeployFile do
    def real = Rails.root.join("config/deploy.yml").read
    def values = { "SMTP_ADDRESS" => "email-smtp.us-east-1.amazonaws.com", "SMTP_PORT" => "587", "MAIL_FROM" => "hi@acme.example" }
    def mail_from_comment = real.lines.grep(/# MAIL_FROM:/)

    def clear_values(text) = YAML.safe_load(text, aliases: true).dig("env", "clear")

    it "sets all three values and keeps every other comment" do
      after = described_class.with_values(real, values)

      expect(clear_values(after)).to include("SMTP_ADDRESS" => values["SMTP_ADDRESS"], "SMTP_PORT" => 587, "MAIL_FROM" => "hi@acme.example")
      expect(after.lines.grep(/^\s*#/)).to eq(real.lines.grep(/^\s*#/) - mail_from_comment)
    end

    it "leaves an existing MAIL_FROM alone when none is given" do
      with_sender = described_class.with_values(real, values)

      after = described_class.with_values(with_sender, values.except("MAIL_FROM").merge("SMTP_ADDRESS" => "smtp.example.org"))

      expect(clear_values(after)).to include("MAIL_FROM" => "hi@acme.example", "SMTP_ADDRESS" => "smtp.example.org")
    end

    it "keeps the MAIL_FROM comment when no sender is given" do
      comment = "    # MAIL_FROM: hello@app.yourdomain.com   # default: noreply@RAILS_HOST\n"
      commented = "env:\n  clear:\n    SMTP_ADDRESS: old.example\n#{comment}"

      expect(described_class.with_values(commented, values.except("MAIL_FROM"))).to include(comment)
    end

    it "finds the MAIL_FROM comment it fills in, in the template's own deploy.yml", :template_only do
      expect(mail_from_comment).to contain_exactly(/^\s+# MAIL_FROM: /)
    end

    it "inserts the port and sender directly after the address when they're absent" do
      bare = "env:\n  clear:\n    SMTP_ADDRESS: old.example\n    OTHER: 1\n"

      after = described_class.with_values(bare, values)

      expect(after).to eq("env:\n  clear:\n    SMTP_ADDRESS: email-smtp.us-east-1.amazonaws.com\n    SMTP_PORT: 587\n    MAIL_FROM: hi@acme.example\n    OTHER: 1\n")
    end

    it "keeps a display name intact" do
      after = described_class.with_values(real, values.merge("MAIL_FROM" => "Acme: Sales <hi@acme.example>"))

      expect(clear_values(after)["MAIL_FROM"]).to eq("Acme: Sales <hi@acme.example>")
    end

    it "is editable only with an uncommented SMTP_ADDRESS under env.clear" do
      expect(described_class.editable?(real)).to be(true)
      expect(described_class.editable?("env:\n  clear:\n    # SMTP_ADDRESS: x\n")).to be(false)
      expect(described_class.editable?("env:\n  secret:\n    - SMTP_ADDRESS\n")).to be(false)
      expect(described_class.editable?("other:\n  SMTP_ADDRESS: x\n")).to be(false)
      expect(described_class.editable?("")).to be(false)
      expect(described_class.editable?(":bad: [")).to be(false)
    end

    it "reads the plain values under env.clear", :template_only do
      expect(described_class.values(real)).to include("SMTP_ADDRESS" => "smtp.postmarkapp.com")
      expect(described_class.values(":bad: [")).to eq({})
    end

    it "accepts a good edit" do
      expect(described_class.safe_edit?(real, described_class.with_values(real, values), values)).to be(true)
    end

    it "refuses an edit that changed another value" do
      before = "env:\n  clear:\n    SMTP_ADDRESS: a\n    OTHER: 1\n"
      after = "env:\n  clear:\n    SMTP_ADDRESS: b\n    OTHER: 2\n"

      expect(described_class.safe_edit?(before, after, { "SMTP_ADDRESS" => "b" })).to be(false)
    end

    it "refuses an edit that doesn't hold the answer" do
      before = "env:\n  clear:\n    SMTP_ADDRESS: a\n"

      expect(described_class.safe_edit?(before, before, { "SMTP_ADDRESS" => "b" })).to be(false)
    end

    it "refuses an edit that changed anything outside env.clear" do
      before = "service: a\nenv:\n  clear:\n    SMTP_ADDRESS: a\n"
      after = "service: b\nenv:\n  clear:\n    SMTP_ADDRESS: b\n"

      expect(described_class.safe_edit?(before, after, { "SMTP_ADDRESS" => "b" })).to be(false)
    end
  end

  describe MailSetup::ProductionCredentials do
    def login = { user_name: "fake-u", password: "abc #def" }
    def touched_env = %w[BUNDLE_GEMFILE BOOTSNAP_CACHE_DIR RAILS_MASTER_KEY RAILS_CREDENTIALS_ENV VISUAL]

    around do |example|
      kept = ENV.to_h.slice(*touched_env)
      ENV["BUNDLE_GEMFILE"] = Rails.root.join("Gemfile").to_s
      ENV["BOOTSNAP_CACHE_DIR"] = Rails.root.join("tmp/cache").to_s
      ENV.delete("RAILS_MASTER_KEY")
      ENV.delete("RAILS_CREDENTIALS_ENV")
      example.run
    ensure
      touched_env.each { |key| ENV[key] = kept[key] }
    end

    def with_app(name: "app")
      root = build_app_fixture(name:)
      yield root
    ensure
      FileUtils.rm_rf(root.dirname) if root
    end

    def build_app_fixture(name: "app")
      root = Pathname.new(Dir.mktmpdir).join(name)
      FileUtils.mkdir_p(root.join("bin"))
      raise "fixture must be outside the checkout" if root.realpath.to_s.start_with?("#{Rails.root.realpath}/")

      %w[config lib].each { |dir| FileUtils.cp_r(Rails.root.join(dir), root) }
      FileUtils.rm_rf(root.join("config/credentials"))
      FileUtils.rm_f([ root.join("config/master.key"), root.join("config/credentials.yml.enc") ])
      %w[bin/rails bin/mail-setup .gitattributes .gitignore].each { |file| FileUtils.cp(Rails.root.join(file), root.join(file)) }
      system(CleanGitEnv::HASH, "git", "-C", root.to_s, "init", "-q", exception: true)
      root
    end

    def raw_write(app, text)
      env = CleanGitEnv::HASH.merge("VISUAL" => %(#{RbConfig.ruby} -e "File.write(ARGV[0], ENV.fetch('CONTENT'))"), "CONTENT" => text)
      system(env, "bin/rails", "credentials:edit", "--environment", "production", chdir: app.to_s, out: File::NULL, err: File::NULL)
    end

    def show(app)
      IO.popen(CleanGitEnv::HASH, %w[bin/rails credentials:show --environment production], chdir: app.to_s, err: File::NULL, &:read)
    end

    it "creates credentials on a first run without printing anything" do
      with_app do |app|
        credentials = described_class.new(root: app.to_s)

        expect { expect(credentials.write_login(**login)).to be(true) }.not_to output.to_stdout_from_any_process

        expect(app.join("config/credentials/production.key")).to exist
        expect(app.join("config/credentials/production.yml.enc")).to exist
        expect(credentials.login_matches?(**login)).to be(true)
        expect(show(app)).to include("secret_key_base")
      end
    end

    it "works from a checkout path with a space" do
      with_app(name: "my app") do |spaced|
        expect(described_class.new(root: spaced.to_s).write_login(**login)).to be(true)
      end
    end

    it "reports a failed re-run, though Rails exits 0, and keeps the old login" do
      with_app do |app|
        credentials = described_class.new(root: app.to_s)
        credentials.write_login(**login)
        failing = described_class.new(root: app.to_s)
        allow(failing).to receive(:stand_in_command).and_return("false")

        expect(failing.write_login(user_name: "new", password: "new")).to be(false)
        expect(credentials.login_matches?(**login)).to be(true)
      end
    end

    it "explains a failed save by its error's name, never the login it was given" do
      with_app do |app|
        failing = described_class.new(root: app.to_s)
        allow(failing).to receive(:stand_in_command).and_return(%(#{RbConfig.ruby} -e "warn STDIN.read; raise ArgumentError"))

        expect(failing.write_login(**login)).to be(false)
        expect(failing.failure).to include("ArgumentError")
        expect(failing.failure).not_to include(login[:user_name])
        expect(failing.failure).not_to include(login[:password])
      end
    end

    it "isn't redirected to staging by RAILS_CREDENTIALS_ENV" do
      with_app do |app|
        credentials = described_class.new(root: app.to_s)
        ENV["RAILS_CREDENTIALS_ENV"] = "staging"

        expect(credentials.write_login(**login)).to be(true)
        expect(app.join("config/credentials/production.yml.enc")).to exist
        expect(app.join("config/credentials/staging.key")).not_to exist
      end
    end

    it "tells a wrong key from invalid YAML" do
      with_app do |app|
        described_class.new(root: app.to_s).write_login(**login)
        expect(described_class.new(root: app.to_s).readability).to eq(:readable)

        key = app.join("config/credentials/production.key")
        good = key.read
        key.write("0" * 32)
        expect(described_class.new(root: app.to_s).readability).to eq(:wrong_key)

        key.write(good)
        raw_write(app, "smtp: bad: yaml: here\n")
        expect(described_class.new(root: app.to_s).readability).to eq(:invalid_yaml)
      end
    end

    it "reads a file with an alias and a date, as the app does" do
      with_app do |app|
        credentials = described_class.new(root: app.to_s)
        raw_write(app, %(base: &b\n  a: 1\ncopy: *b\nwhen: 2026-01-01\nmailer:\n  from: hi@acme.example\nsmtp:\n  user_name: "u"\n  password: "p"\n))

        expect(credentials.readability).to eq(:readable)
        expect(credentials.login_matches?(user_name: "u", password: "p")).to be(true)
        expect(credentials.mailer_from).to eq("hi@acme.example")
      end
    end

    it "stays consistent across a run when another fork's key is exported" do
      with_app do |app|
        ENV["RAILS_MASTER_KEY"] = "b" * 32
        changes = MailSetup::KeyDecision.decide(root: app.to_s, env: ENV)
        run = described_class.new(root: app.to_s, env: changes)

        expect(run.write_login(**login)).to be(true)
        expect(app.join("config/credentials/production.key")).to exist
        expect(run.login_matches?(**login)).to be(true)
      end
    end

    it "sees a missing login field" do
      with_app do |app|
        credentials = described_class.new(root: app.to_s)
        raw_write(app, %(smtp:\n  user_name: "u"\n))

        expect(credentials.login?).to be(false)
      end
    end

    context "with a recording bin/rails" do
      def with_recording_app
        with_app do |app|
          log = app.join("rails.log")
          FileUtils.mv(app.join("bin/rails"), app.join("bin/rails.real"))
          app.join("bin/rails").write(<<~SHIM)
            #!/usr/bin/env ruby
            require "json"
            secrets = #{[ login[:user_name], login[:password] ].inspect}
            found = ENV.to_h.values.any? { |value| secrets.any? { |secret| value.include?(secret) } }
            call = { argv: ARGV, visual: ENV["VISUAL"], redirected: ENV.key?("RAILS_CREDENTIALS_ENV"), secret_in_env: found }
            File.write(#{log.to_s.inspect}, JSON.generate(call) + "\\n", mode: "a")
            exec(File.expand_path("rails.real", __dir__), *ARGV)
          SHIM
          app.join("bin/rails").chmod(0o755)
          yield app, log
        end
      end

      def leaks(text, secrets) = secrets.select { |secret| text.include?(secret) }

      it "keeps the login and key out of arguments, environment and deploy.yml" do
        with_recording_app do |app, log|
          credentials = described_class.new(root: app.to_s)
          ENV["VISUAL"] = "decoy"
          credentials.write_login(**login)
          credentials.login_matches?(**login)
          key = app.join("config/credentials/production.key").read.strip

          calls = log.readlines.map { |line| JSON.parse(line) }
          edit = calls.find { |call| call["argv"].first == "credentials:edit" }

          expect(leaks(log.read + app.join("config/deploy.yml").read, [ login[:user_name], login[:password], key ])).to be_empty
          expect(calls.map { |call| call["secret_in_env"] }).to all(be(false))
          expect(edit["visual"]).to include("--write-login")
          expect(edit["redirected"]).to be(false)
        end
      end

      it "has a scanner that finds a planted secret" do
        with_recording_app do |_app, log|
          log.write("planted-sentinel")

          expect(leaks(log.read, [ "planted-sentinel" ])).to eq([ "planted-sentinel" ])
        end
      end

      it "has a shim that notices a login in the environment" do
        with_recording_app do |app, log|
          credentials = described_class.new(root: app.to_s)
          ENV["PLANTED_LOGIN"] = login[:password]
          credentials.write_login(**login)

          expect(log.readlines.map { |line| JSON.parse(line)["secret_in_env"] }).to all(be(true))
        ensure
          ENV.delete("PLANTED_LOGIN")
        end
      end

      it "doesn't record the parent's environment" do
        with_recording_app do |app, log|
          credentials = described_class.new(root: app.to_s)
          ENV["PARENT_VALUE"] = "must-stay-out-of-the-log"
          credentials.write_login(**login)

          expect(log.read.include?("must-stay-out-of-the-log")).to be(false)
        ensure
          ENV.delete("PARENT_VALUE")
        end
      end
    end
  end

  describe "bin/mail-setup --write-login" do
    def with_credentials_file(text)
      Dir.mktmpdir do |dir|
        file = Pathname.new(dir).join("credentials.yml")
        file.write(text)
        yield file
      end
    end

    def stand_in(file, stdin)
      Open3.capture3(RbConfig.ruby, Rails.root.join("bin/mail-setup").to_s, "--write-login", file.to_s, stdin_data: stdin)
    end

    it "writes the login when the edit is safe, printing nothing" do
      with_credentials_file("a: 1\n") do |file|
        out, err, status = stand_in(file, %({"user_name":"u","password":"p"}))

        expect([ out, status.exitstatus ]).to eq([ "", 0 ])
        expect(err.lines.grep(/\bp\b/)).to be_empty
        expect(YAML.unsafe_load(file.read)["smtp"]).to eq("user_name" => "u", "password" => "p")
      end
    end

    it "leaves a file it can't edit safely untouched, exits 1 and prints nothing" do
      with_credentials_file("a: b: c\n") do |file|
        out, _err, status = stand_in(file, %({"user_name":"FAKESECRET","password":"FAKESECRET"}))

        expect(file.read).to eq("a: b: c\n")
        expect([ out, status.exitstatus ]).to eq([ "", 1 ])
      end
    end

    it "prints no value when its input is broken" do
      with_credentials_file("a: 1\n") do |file|
        out, err, status = stand_in(file, "FAKESECRET not json")

        expect(file.read).to eq("a: 1\n")
        expect(status.exitstatus).to eq(1)
        expect(out + err).not_to include("FAKESECRET")
      end
    end

    it "names the error it stopped on, so the caller can say why" do
      with_credentials_file("a: 1\n") do |file|
        _out, err, _status = stand_in(file, "FAKESECRET not json")

        expect(err).to include("JSON::ParserError")
      end
    end
  end

  describe MailSetup::EditorFailure do
    def status(code) = instance_double(Process::Status, success?: code.zero?, exitstatus: code)

    it "gives the exit status and the errors named in the output" do
      reason = described_class.reason(status(1), "x.rb:1: bad thing (Psych::SyntaxError)\nfrom y.rb\n", secrets: [ "tok" ])

      expect(reason).to eq("bin/rails credentials:edit exited with status 1, reporting Psych::SyntaxError.")
    end

    it "says the login was missing afterwards when Rails exited 0" do
      expect(described_class.reason(status(0), "Editing...\n", secrets: [ "tok" ]))
        .to eq("bin/rails credentials:edit finished, but the login wasn't in the file afterwards.")
    end

    it "keeps everything but error names out, and drops a name that is the login" do
      output = "Errno::ENOENT for SENTINEL-LOGIN\nSentinelLoginError\n"
      reason = described_class.reason(status(1), output, secrets: [ "SENTINEL-LOGIN", "SentinelLoginError" ])

      expect(reason).to include("Errno::ENOENT")
      expect(reason).not_to include("SENTINEL-LOGIN", "SentinelLoginError")
    end
  end

  describe MailSetup::KeyDecision do
    def with_root
      Dir.mktmpdir do |dir|
        root = Pathname.new(dir)
        FileUtils.mkdir_p(root.join("config/credentials"))
        yield root
      end
    end

    def key_file(root) = root.join("config/credentials/production.key")
    def enc_file(root) = root.join("config/credentials/production.yml.enc")
    def no_history = ->(_path) { false }

    def decide(root, env: {}, history: no_history) = described_class.decide(root: root.to_s, env:, history:)

    it "stops when the exported key differs from production.key, without printing either" do
      with_root do |root|
        key_file(root).write("a" * 32)
        enc_file(root).write("x")

        expect { decide(root, env: { "RAILS_MASTER_KEY" => "b" * 32 }) }.to raise_error(MailSetup::Stop) { |error|
          expect(error.message).to include("unset RAILS_MASTER_KEY")
          expect(error.message).not_to include("a" * 32, "b" * 32)
        }
      end
    end

    it "unsets an exported key when there's no credentials file yet" do
      with_root do |root|
        expect(decide(root, env: { "RAILS_MASTER_KEY" => "b" * 32 })).to eq("RAILS_MASTER_KEY" => nil)
      end
    end

    it "uses an exported key when the file exists and there's no production.key" do
      with_root do |root|
        enc_file(root).write("x")

        expect(decide(root, env: { "RAILS_MASTER_KEY" => "b" * 32 })).to eq({})
      end
    end

    it "continues when the exported key matches production.key" do
      with_root do |root|
        key_file(root).write("#{"a" * 32}\n")
        enc_file(root).write("x")

        expect(decide(root, env: { "RAILS_MASTER_KEY" => "a" * 32 })).to eq({})
      end
    end

    it "stops on a comma-separated key" do
      with_root do |root|
        expect { decide(root, env: { "RAILS_MASTER_KEY" => "#{"a" * 32},#{"b" * 32}" }) }
          .to raise_error(MailSetup::Stop, /one key/)
      end
    end

    it "stops when the file exists with no key at all, creating none" do
      with_root do |root|
        enc_file(root).write("x")

        expect { decide(root) }.to raise_error(MailSetup::Stop, /whoever set/)
        expect(key_file(root)).not_to exist
      end
    end

    it "refuses when git history has a credentials file and the disk doesn't" do
      with_root do |root|
        expect { decide(root, history: ->(path) { path == MailSetup::ProductionCredentials::FILE }) }
          .to raise_error(MailSetup::Stop, /git history/)
      end
    end

    it "continues to a first run when there are no credentials anywhere" do
      with_root do |root|
        expect(decide(root)).to eq({})
      end
    end

    it "notices root credentials that a new production file would replace" do
      with_root do |root|
        root.join("config/credentials.yml.enc").write("x")

        expect(described_class.replaces_root?(root: root.to_s)).to be(true)
        enc_file(root).write("x")
        expect(described_class.replaces_root?(root: root.to_s)).to be(false)
      end
    end

    it "reads history through git, seeing a credentials file that was committed and removed" do
      with_root do |root|
        system(CleanGitEnv::HASH, "git", "-C", root.to_s, "init", "-q", exception: true)
        enc_file(root).write("x")
        system(CleanGitEnv::HASH, "git", "-C", root.to_s, "add", ".", exception: true)
        system(CleanGitEnv::HASH, "git", "-C", root.to_s, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "x", exception: true)
        enc_file(root).delete

        expect { described_class.decide(root: root.to_s, env: {}) }.to raise_error(MailSetup::Stop, /git history/)
      end
    end
  end

  describe MailSetup::Prompts do
    def prompts(*answers, output: StringIO.new)
      input = StringIO.new(answers.join)
      def input.noecho = yield(self)
      described_class.new(input:, output:)
    end

    describe "#secret" do
      def flushing_prompts(*answers)
        flushes = []
        input = StringIO.new(answers.join)
        def input.noecho = yield(self)
        input.define_singleton_method(:iflush) { flushes << :flushed }
        [ described_class.new(input:, output: StringIO.new), flushes ]
      end

      it "flushes pending input when the token prompt reads a blank line" do
        prompts, flushes = flushing_prompts("\n", "the-rest-of-a-paste\n")

        expect(prompts.secret("Token")).to be_nil
        expect(flushes).to eq([ :flushed ])
      end

      it "doesn't flush after a real token" do
        prompts, flushes = flushing_prompts("tok-123\n")

        expect(prompts.secret("Token")).to eq("tok-123")
        expect(flushes).to be_empty
      end

      it "says typing is hidden" do
        output = StringIO.new

        prompts("tok\n", output:).secret("Server API token")

        expect(output.string).to include("Server API token", "typing is hidden")
      end

      it "strips what a paste brings along" do
        expect(prompts("  tok-123 \n").secret("Token")).to eq("tok-123")
      end

      it "treats a bare Enter as declining" do
        expect(prompts("\n").secret("Token")).to be_nil
      end

      it "treats the end of input as declining" do
        expect(prompts.secret("Token")).to be_nil
      end

      it "asks again after whitespace alone" do
        expect(prompts("   \n", "tok\n").secret("Token")).to eq("tok")
      end

      it "asks again after a space in the middle" do
        expect(prompts("tok tok\n", "tok\n").secret("Token")).to eq("tok")
      end

      it "asks again after a control character" do
        expect(prompts("to\ak\n", "tok\n").secret("Token")).to eq("tok")
      end

      it "asks again after invalid bytes, without raising or repeating them" do
        output = StringIO.new

        expect(prompts("FAKE\xFF\n", "tok\n", output:).secret("Token")).to eq("tok")
        expect(output.string).not_to include("FAKE")
      end

      it "raises Declined on Ctrl-C" do
        input = StringIO.new
        def input.noecho = raise(Interrupt)

        expect { described_class.new(input:, output: StringIO.new).secret("Token") }.to raise_error(MailSetup::Declined)
      end
    end

    describe "#sender" do
      it "refuses a value without an @" do
        expect(prompts("nope\n", "hi@acme.example\n").sender(current: nil, logins: [])).to eq("hi@acme.example")
      end

      it "accepts a display name" do
        expect(prompts("Acme <hi@acme.example>\n").sender(current: nil, logins: [])).to eq("Acme <hi@acme.example>")
      end

      it "returns nil for a blank answer, keeping the line" do
        output = StringIO.new

        expect(prompts("\n", output:).sender(current: "old@acme.example", logins: [])).to be_nil
        expect(output.string).to include("old@acme.example")
      end

      it "refuses a pasted login without repeating it" do
        output = StringIO.new

        expect(prompts("FAKE@TOKEN\n", "hi@acme.example\n", output:).sender(current: nil, logins: [ "FAKE@TOKEN" ])).to eq("hi@acme.example")
        expect(output.string).not_to include("FAKE@TOKEN")
      end
    end

    describe "#address" do
      it "refuses something that isn't a hostname" do
        expect(prompts("bad host\n", "smtp.acme.example\n").address).to eq("smtp.acme.example")
      end
    end

    describe "#port" do
      it "refuses something that isn't a port" do
        expect(prompts("abc\n", "99999\n", "2525\n").port).to eq("2525")
      end

      it "refuses 465 and says why" do
        output = StringIO.new

        expect(prompts("465\n", "587\n", output:).port).to eq("587")
        expect(output.string).to include("STARTTLS")
      end

      it "defaults to 587" do
        expect(prompts("\n").port).to eq("587")
      end
    end

    describe "#region" do
      it "refuses something that isn't an AWS region" do
        expect(prompts("nope\n", "us-east-1\n").region).to eq("us-east-1")
      end
    end

    describe "#choice" do
      it "numbers the options and asks until one is picked" do
        output = StringIO.new

        expect(prompts("9\n", "2\n", output:).choice("Provider", %w[A B])).to eq("B")
        expect(output.string).to include("1) A", "2) B")
      end
    end

    describe "#confirm" do
      it "takes the default on a bare Enter" do
        expect(prompts("\n").confirm("Sure?", default: false)).to be(false)
        expect(prompts("\n").confirm("Sure?", default: true)).to be(true)
      end

      it "reads a yes" do
        expect(prompts("y\n").confirm("Sure?", default: false)).to be(true)
      end

      it "asks again after invalid bytes" do
        expect(prompts("\xFF y\n", "y\n").confirm("Sure?", default: false)).to be(true)
      end
    end

    it "raises Declined at the end of input on an echoed prompt" do
      expect { prompts.choice("Provider", %w[A B]) }.to raise_error(MailSetup::Declined)
    end
  end

  describe "hidden prompts in a real terminal" do
    def script = Rails.root.join("bin/mail-setup").to_s

    # Writes only once the prompt is up and echo is off, or after the wait runs out.
    def drive(code, prompts, echo_off_wait: 10)
      seen = +""
      PTY.spawn(RbConfig.ruby, "-e", code) do |reader, writer, pid|
        prompts.each_with_index do |prompt, index|
          deadline = Time.now + 15
          until seen.include?(prompt)
            raise "no prompt #{prompt.inspect}" if Time.now > deadline

            seen << reader.read_nonblock(4096, exception: false).to_s if reader.wait_readable(0.1)
          end
          wait_until = Time.now + echo_off_wait
          sleep(0.005) while reader.echo? && Time.now < wait_until
          yield(writer, index)
        end
        begin
          loop { seen << reader.readpartial(4096) }
        rescue Errno::EIO, EOFError
          nil
        end
        Process.wait(pid)
      end
      seen
    end

    it "doesn't echo what's typed, at either of two prompts" do
      code = %(load #{script.inspect}; p = MailSetup::Prompts.new; p.secret("First"); p.secret("Second"))
      seen = drive(code, %w[First Second]) { |writer, index| writer.puts("TYPED#{index}") }

      expect(seen).to include("First", "Second")
      expect(seen).not_to include("TYPED0")
      expect(seen).not_to include("TYPED1")
    end

    it "has a driver that catches a second prompt that echoes" do
      code = %(require "io/console"; print "First "; $stdin.noecho(&:gets); print "Second "; $stdin.gets)
      seen = drive(code, %w[First Second], echo_off_wait: 1) { |writer, index| writer.puts("TYPED#{index}") }

      expect(seen).not_to include("TYPED0")
      expect(seen).to include("TYPED1")
    end

    it "restores echo after Ctrl-C at a hidden prompt" do
      code = <<~RUBY_CODE
        load #{script.inspect}
        begin
          MailSetup::Prompts.new.secret("First")
        rescue MailSetup::Declined
          puts "declined, echo is #{'#'}{$stdin.echo?}"
        end
      RUBY_CODE
      seen = drive(code, %w[First]) { |writer, _index| writer.write("\x03") }

      expect(seen).to include("declined, echo is true")
    end
  end

  describe "the flow" do
    def build_credentials
      instance_double(MailSetup::ProductionCredentials, readability: :readable, login?: false, mailer_from: nil, write_login: true, failure: nil)
    end

    def git(root, *args) = system(CleanGitEnv::HASH, "git", "-C", root.to_s, *args, exception: true)

    # Yields a committed checkout with its output buffer, credentials double and the env the flow runs under.
    def with_flow_dir(env: {})
      Dir.mktmpdir do |dir|
        root = Pathname.new(dir)
        FileUtils.mkdir_p(root.join("config/credentials"))
        root.join("config/application.rb").write("module MyApp\nend\n")
        FileUtils.cp(Rails.root.join("config/deploy.yml"), root.join("config/deploy.yml"))
        git(root, "init", "-q")
        git(root, "add", ".")
        git(root, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "x")
        yield Struct.new(:root, :output, :credentials, :env).new(root, StringIO.new, build_credentials, env)
      end
    end

    def deploy(flow_dir) = flow_dir.root.join("config/deploy.yml")

    def flow(flow_dir, *answers, tty: true)
      allow($stdin).to receive(:tty?).and_return(tty)
      input = StringIO.new(answers.map { |answer| "#{answer}\n" }.join)
      def input.noecho = yield(self)
      prompts = MailSetup::Prompts.new(input:, output: flow_dir.output)
      described_class.new(root: flow_dir.root.to_s, prompts:, credentials: flow_dir.credentials, env: flow_dir.env, output: flow_dir.output).tap do |setup|
        allow(setup).to receive(:bundle_available?).and_return(true)
      end
    end

    def clear(flow_dir) = YAML.safe_load(deploy(flow_dir).read, aliases: true).dig("env", "clear")

    def write_credentials_files(flow_dir)
      flow_dir.root.join("config/credentials/production.yml.enc").write("x")
      flow_dir.root.join("config/credentials/production.key").write("x")
    end

    describe "stopping before it asks anything" do
      it "needs a terminal" do
        with_flow_dir do |flow_dir|
          setup = flow(flow_dir, tty: false)

          expect(setup.run).to eq(1)
          expect(flow_dir.output.string).to include("terminal")
          expect(flow_dir.credentials).not_to have_received(:write_login)
        end
      end

      it "needs the bundle" do
        with_flow_dir do |flow_dir|
          setup = flow(flow_dir)
          allow(setup).to receive(:bundle_available?).and_return(false)

          expect(setup.run).to eq(1)
          expect(flow_dir.output.string).to include("bin/setup")
        end
      end

      it "needs a fork, and says to run bin/fork" do
        with_flow_dir do |flow_dir|
          flow_dir.root.join("config/application.rb").write("module ModelrailsBase\nend\n")
          git(flow_dir.root, "add", ".")
          git(flow_dir.root, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "y")

          expect(flow(flow_dir).run).to eq(1)
          expect(flow_dir.output.string).to include("bin/fork")
        end
      end

      it "proceeds on a renamed repo with no .fork.yml" do
        with_flow_dir do |flow_dir|
          expect(flow(flow_dir, "1", "tok", "").run).to eq(0)
        end
      end

      context "when bin/production-setup runs it" do
        it "leaves the commit, back-up and deploy steps to bin/production-setup" do
          with_flow_dir(env: { "PRODUCTION_SETUP" => "1" }) do |flow_dir|
            expect(flow(flow_dir, "1", "tok", "").run).to eq(0)

            expect(flow_dir.output.string).to include("nothing has been sent yet")
            expect(flow_dir.output.string).not_to include("Do this now")
          end
        end
      end

      it "gives a wrong key its own sentence" do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive_messages(readability: :wrong_key)
          write_credentials_files(flow_dir)

          expect(flow(flow_dir).run).to eq(1)
          expect(flow_dir.output.string).to include("right key")
          expect(flow_dir.output.string).not_to include("Choose")
        end
      end

      it "gives invalid YAML its own sentence, naming the repair" do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive_messages(readability: :invalid_yaml)
          write_credentials_files(flow_dir)

          expect(flow(flow_dir).run).to eq(1)
          expect(flow_dir.output.string).to include("unset RAILS_MASTER_KEY", "bin/rails encrypted:edit config/credentials/production.yml.enc --key config/credentials/production.key")
        end
      end
    end

    describe "opening" do
      it "says what's needed, and whether deploy.yml can be written, before asking" do
        with_flow_dir do |flow_dir|
          flow(flow_dir, "1", "tok", "").run

          expect(flow_dir.output.string.index("login")).to be < flow_dir.output.string.index("1) Postmark")
          expect(flow_dir.output.string).to include("config/deploy.yml will be updated")
        end
      end

      it "says when deploy.yml can't be written" do
        with_flow_dir do |flow_dir|
          deploy(flow_dir).delete

          flow(flow_dir, "1", "tok", "").run

          expect(flow_dir.output.string).to include("set by hand")
        end
      end

      it "changes nothing when the developer stops at the first question" do
        with_flow_dir do |flow_dir|
          before = deploy(flow_dir).read

          expect(flow(flow_dir).run).to eq(1)
          expect(deploy(flow_dir).read).to eq(before)
          expect(flow_dir.credentials).not_to have_received(:write_login)
        end
      end
    end

    describe "providers" do
      it "stores one Postmark token as both fields" do
        with_flow_dir do |flow_dir|
          flow(flow_dir, "1", "tok", "").run

          expect(flow_dir.credentials).to have_received(:write_login).with(user_name: "tok", password: "tok")
          expect(clear(flow_dir)).to include("SMTP_ADDRESS" => "smtp.postmarkapp.com", "SMTP_PORT" => 587)
        end
      end

      it "builds the SES address from a region" do
        with_flow_dir do |flow_dir|
          flow(flow_dir, "2", "us-east-1", "user", "pass", "hi@acme.example").run

          expect(flow_dir.credentials).to have_received(:write_login).with(user_name: "user", password: "pass")
          expect(clear(flow_dir)).to include("SMTP_ADDRESS" => "email-smtp.us-east-1.amazonaws.com", "MAIL_FROM" => "hi@acme.example")
        end
      end

      it "asks another server for its address and port, refusing 465" do
        with_flow_dir do |flow_dir|
          flow(flow_dir, "3", "smtp.acme.example", "465", "2525", "user", "pass", "").run

          expect(clear(flow_dir)).to include("SMTP_ADDRESS" => "smtp.acme.example", "SMTP_PORT" => 2525)
          expect(flow_dir.output.string).to include("STARTTLS")
        end
      end

      it "refuses a pasted login as the sender" do
        with_flow_dir do |flow_dir|
          flow(flow_dir, "2", "us-east-1", "user", "p@ss", "p@ss", "hi@acme.example").run

          expect(clear(flow_dir)["MAIL_FROM"]).to eq("hi@acme.example")
        end
      end
    end

    describe "when to ask for a login" do
      it "requires one when the address changes, and writes nothing without it" do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive_messages(login?: true)
          write_credentials_files(flow_dir)
          before = deploy(flow_dir).read

          expect(flow(flow_dir, "2", "us-east-1", "").run).to eq(1)
          expect(deploy(flow_dir).read).to eq(before)
          expect(flow_dir.credentials).not_to have_received(:write_login)
        end
      end

      it "counts an address it can't read as changed" do
        with_flow_dir do |flow_dir|
          deploy(flow_dir).delete
          allow(flow_dir.credentials).to receive(:login?).and_return(true)

          expect(flow(flow_dir, "1", "").run).to eq(1)
          expect(flow_dir.credentials).not_to have_received(:write_login)
        end
      end

      it "offers Replace login?, default No, when the address is unchanged and a login exists", :template_only do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive(:login?).and_return(true)

          expect(flow(flow_dir, "1", "", "new@acme.example").run).to eq(0)
          expect(flow_dir.output.string).to include("Replace login?")
          expect(flow_dir.credentials).not_to have_received(:write_login)
          expect(clear(flow_dir)["MAIL_FROM"]).to eq("new@acme.example")
        end
      end

      it "replaces the login on a yes", :template_only do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive(:login?).and_return(true)

          flow(flow_dir, "1", "y", "new-token", "").run

          expect(flow_dir.credentials).to have_received(:write_login).with(user_name: "new-token", password: "new-token")
        end
      end

      it "asks when a field is missing, though the address is unchanged" do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive(:login?).and_return(false)

          flow(flow_dir, "1", "tok", "").run

          expect(flow_dir.output.string).not_to include("Replace login?")
          expect(flow_dir.credentials).to have_received(:write_login)
        end
      end
    end

    it "asks before replacing root credentials, defaulting to No" do
      with_flow_dir do |flow_dir|
        flow_dir.root.join("config/credentials.yml.enc").write("x")

        expect(flow(flow_dir, "").run).to eq(1)
        expect(flow_dir.output.string).to include("config/credentials.yml.enc")
        expect(flow_dir.credentials).not_to have_received(:write_login)
      end
    end

    it "leaves deploy.yml alone when the credentials write fails" do
      with_flow_dir do |flow_dir|
        allow(flow_dir.credentials).to receive(:write_login).and_return(false)
        before = deploy(flow_dir).read

        expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
        expect(deploy(flow_dir).read).to eq(before)
        expect(flow_dir.output.string).to include("deploy.yml wasn't touched")
      end
    end

    describe "deploy.yml" do
      it "still writes credentials when it can't be edited" do
        with_flow_dir do |flow_dir|
          deploy(flow_dir).write("service: x\n")

          expect(flow(flow_dir, "1", "tok", "").run).to eq(0)
          expect(flow_dir.credentials).to have_received(:write_login)
          expect(deploy(flow_dir).read).to eq("service: x\n")
        end
      end

      it "keeps the file as it was, and exits 1, when its edit doesn't check out" do
        with_flow_dir do |flow_dir|
          before = deploy(flow_dir).read
          allow(MailSetup::DeployFile).to receive(:safe_edit?).and_return(false)

          expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
          expect(deploy(flow_dir).read).to eq(before)
          expect(flow_dir.output.string).to include("SMTP_ADDRESS=smtp.postmarkapp.com")
        end
      end

      it "doesn't say the login changed when it was kept and the edit failed" do
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive(:login?).and_return(true)
          allow(MailSetup::DeployFile).to receive(:safe_edit?).and_return(false)

          expect(flow(flow_dir, "1", "", "").run).to eq(1)
          expect(flow_dir.output.string).not_to include("new login is saved")
        end
      end

      it "says a new login is saved when the edit fails after writing one" do
        with_flow_dir do |flow_dir|
          allow(MailSetup::DeployFile).to receive(:safe_edit?).and_return(false)

          expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
          expect(flow_dir.output.string).to include("new login is saved")
        end
      end

      it "still gives the key backup when the edit fails on a first run" do
        with_flow_dir do |flow_dir|
          write_credentials_files(flow_dir)
          flow_dir.root.join(".gitignore").write("config/credentials/*.key\n")
          allow(MailSetup::DeployFile).to receive(:safe_edit?).and_return(false)

          expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
          expect(flow_dir.output.string).to include("password manager")
        end
      end
    end

    describe "swap warnings" do
      def with_postmark_deployed(&)
        with_flow_dir do |flow_dir|
          allow(flow_dir.credentials).to receive(:login?).and_return(true)
          deploy(flow_dir).write("env:\n  clear:\n    SMTP_ADDRESS: smtp.postmarkapp.com\n    SMTP_PORT: 587\n    MAIL_FROM: old@acme.example\n")
          yield flow_dir
        end
      end

      it "warns that the sender's domain must be verified at the new provider" do
        with_postmark_deployed do |flow_dir|
          flow(flow_dir, "2", "us-east-1", "user", "pass", "").run

          expect(flow_dir.output.string).to include("old@acme.example", "verified at the new provider")
        end
      end

      it "warns about a sender from mailer.from too" do
        with_postmark_deployed do |flow_dir|
          deploy(flow_dir).write(deploy(flow_dir).read.sub("MAIL_FROM: old@acme.example", "# MAIL_FROM: x"))
          allow(flow_dir.credentials).to receive(:mailer_from).and_return("cred@acme.example")

          flow(flow_dir, "2", "us-east-1", "user", "pass", "").run

          expect(flow_dir.output.string).to include("cred@acme.example", "verified at the new provider")
        end
      end

      it "warns about staging when staging has its own credentials" do
        with_postmark_deployed do |flow_dir|
          flow_dir.root.join("config/credentials/staging.yml.enc").write("x")

          flow(flow_dir, "2", "us-east-1", "user", "pass", "").run

          expect(flow_dir.output.string).to include("staging", "old login")
        end
      end

      it "doesn't warn about staging for deploy.staging.yml alone" do
        with_postmark_deployed do |flow_dir|
          flow_dir.root.join("config/deploy.staging.yml").write("x: 1\n")

          expect(flow(flow_dir, "2", "us-east-1", "user", "pass", "").run).to eq(0)
          expect(flow_dir.output.string).not_to include("old login")
        end
      end
    end

    it "shows the current address and sender on a re-run, and never the login" do
      with_flow_dir do |flow_dir|
        allow(flow_dir.credentials).to receive(:login?).and_return(true)

        flow(flow_dir, "1", "y", "SENTINEL-LOGIN", "").run

        expect(flow_dir.output.string).to include("smtp.postmarkapp.com")
        expect(flow_dir.output.string).not_to include("SENTINEL-LOGIN")
      end
    end

    it "closes with what changed, the status and no login" do
      with_flow_dir do |flow_dir|
        flow(flow_dir, "1", "SENTINEL-LOGIN", "hi@acme.example").run

        expect(flow_dir.output.string).to include("Postmark: smtp.postmarkapp.com, sending as hi@acme.example", "git add config/deploy.yml\n")
        expect(flow_dir.output.string).not_to include("SENTINEL-LOGIN")
      end
    end

    it "uses the app's name and preset from .fork.yml" do
      with_flow_dir do |flow_dir|
        flow_dir.root.join(".fork.yml").write("name: my_app\npreset: shared\n")
        write_credentials_files(flow_dir)

        flow(flow_dir, "1", "tok", "").run

        expect(flow_dir.output.string).to include('labelled "my_app"', "TENANCY_OWNER_EMAIL")
      end
    end

    it "skips the key backup once the credentials file is committed", :template_only do
      with_flow_dir do |flow_dir|
        allow(flow_dir.credentials).to receive(:login?).and_return(true)

        expect(flow(flow_dir, "1", "", "").run).to eq(0)
        expect(flow_dir.output.string).not_to include("password manager")
      end
    end

    context "with a credentials file that was never committed" do
      it "still asks for the key backup, because an interrupted first run left the file" do
        with_flow_dir do |flow_dir|
          write_credentials_files(flow_dir)
          flow_dir.root.join(".gitignore").write("config/credentials/*.key\n")

          flow(flow_dir, "1", "tok", "").run

          expect(flow_dir.output.string).to include("password manager", "git add config/credentials/production.yml.enc")
        end
      end
    end

    it "doesn't claim nothing was written when stopped during the write" do
      with_flow_dir do |flow_dir|
        allow(flow_dir.credentials).to receive(:write_login).and_raise(Interrupt)

        expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
        expect(flow_dir.output.string).not_to include("Nothing was written")
        expect(flow_dir.output.string).to include("Run bin/mail-setup again")
      end
    end

    it "does say nothing was written when stopped while asking" do
      with_flow_dir do |flow_dir|
        expect(flow(flow_dir, "1").run).to eq(1)
        expect(flow_dir.output.string).to include("Nothing was written")
      end
    end

    describe "the last line" do
      def enc(flow_dir) = flow_dir.root.join("config/credentials/production.yml.enc")
      def key(flow_dir) = flow_dir.root.join("config/credentials/production.key")

      def last_lines(flow_dir, count) = flow_dir.output.string.lines.last(count).map(&:chomp)

      def rails_writes(flow_dir, *files, saved: true)
        allow(flow_dir.credentials).to receive(:write_login) do
          files.each { |file| file.write("written") }
          saved
        end
      end

      it "names each file a first run wrote, marking the new ones" do
        with_flow_dir do |flow_dir|
          rails_writes(flow_dir, enc(flow_dir), key(flow_dir))

          expect(flow(flow_dir, "1", "tok", "hi@acme.example").run).to eq(0)
          expect(last_lines(flow_dir, 1)).to eq([ "Wrote config/credentials/production.yml.enc (new), config/credentials/production.key (new), config/deploy.yml." ])
        end
      end

      it "says deploy.yml already has the answers, then what was written", :template_only do
        with_flow_dir do |flow_dir|
          rails_writes(flow_dir, enc(flow_dir), key(flow_dir))

          expect(flow(flow_dir, "1", "tok", "").run).to eq(0)
          expect(last_lines(flow_dir, 2)).to eq([
            "config/deploy.yml already has these values, so it wasn't changed.",
            "Wrote config/credentials/production.yml.enc (new), config/credentials/production.key (new)."
          ])
        end
      end

      it "marks a rewritten file without (new)", :template_only do
        with_flow_dir do |flow_dir|
          enc(flow_dir).write("before")
          key(flow_dir).write("key")
          git(flow_dir.root, "add", ".")
          git(flow_dir.root, "-c", "user.email=t@example.com", "-c", "user.name=T", "commit", "-qm", "creds")
          rails_writes(flow_dir, enc(flow_dir))

          expect(flow(flow_dir, "1", "tok", "").run).to eq(0)
          expect(last_lines(flow_dir, 1)).to eq([ "Wrote config/credentials/production.yml.enc." ])
        end
      end

      it "says why a save failed, and names the key it left behind" do
        with_flow_dir do |flow_dir|
          rails_writes(flow_dir, key(flow_dir), saved: false)
          allow(flow_dir.credentials).to receive(:failure).and_return("bin/rails credentials:edit exited with status 1.")

          expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
          expect(flow_dir.output.string).to include("wasn't touched. bin/rails credentials:edit exited with status 1. Run bin/rails")
          expect(last_lines(flow_dir, 1)).to eq([ "Wrote config/credentials/production.key (new)." ])
        end
      end

      it "ends on Nothing was written when a failed save left no file behind" do
        with_flow_dir do |flow_dir|
          rails_writes(flow_dir, saved: false)

          expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
          expect(last_lines(flow_dir, 1)).to eq([ "Nothing was written." ])
        end
      end

      it "ends on Nothing was written, once, when stopped before asking" do
        with_flow_dir do |flow_dir|
          expect(flow(flow_dir, tty: false).run).to eq(1)
          expect(last_lines(flow_dir, 1)).to eq([ "Nothing was written." ])
          expect(flow_dir.output.string.scan("Nothing was written").size).to eq(1)
        end
      end

      it "ends on Nothing was written, once, when stopped while asking" do
        with_flow_dir do |flow_dir|
          expect(flow(flow_dir, "1").run).to eq(1)
          expect(last_lines(flow_dir, 1)).to eq([ "Nothing was written." ])
          expect(flow_dir.output.string.scan("Nothing was written").size).to eq(1)
        end
      end
    end

    it "prints a fixed sentence for an unexpected error, without its message" do
      with_flow_dir do |flow_dir|
        allow(flow_dir.credentials).to receive(:write_login).and_raise(StandardError, "FAKE-LOGIN in a message")

        expect(flow(flow_dir, "1", "tok", "").run).to eq(1)
        expect(flow_dir.output.string).not_to include("FAKE-LOGIN")
        expect(flow_dir.output.string).to include("stopped")
      end
    end
  end

  describe MailSetup::ClosingMessage do
    def defaults
      {
        provider: "Postmark", address: "smtp.postmarkapp.com", port: "587", sender: "hello@example.org",
        changed_files: %w[config/credentials/production.yml.enc config/deploy.yml .gitignore], first_run: true,
        deploy_written: true, signup_mode: nil, preset: nil, rails_host: nil,
        master_key_set: false, app_name: "my_app", warnings: []
      }
    end

    def text(**overrides) = described_class.text(**defaults, **overrides)

    it "says everything the design asks for, in order" do
      expected = [
        "nothing has been sent yet",
        "Postmark: smtp.postmarkapp.com, sending as hello@example.org",
        "Do this now",
        "git add config/credentials/production.yml.enc config/deploy.yml .gitignore",
        "config/credentials/production.key", 'labelled "my_app"',
        "git diff, git show, git log -p and git commit -v",
        "Before you deploy",
        "bin/rails deploy:check", "RAILS_HOST", "encryption keys",
        "verified", "follow the quickstart, /docs/developer/quickstart",
        "After you deploy",
        "bin/kamal console", "User.create!", "an address with no account gets no email",
        "bin/kamal logs", "5 links", "suppressed",
        "SMTP_ADDRESS=smtp.postmarkapp.com", "SMTP_PORT=587", "MAIL_FROM=hello@example.org"
      ]
      positions = expected.map { |phrase| text.index(phrase) }

      expect(positions).to all(be_an(Integer))
      expect(positions).to eq(positions.sort)
    end

    it "keeps only this run's details when bin/production-setup will print the rest" do
      message = text(brief: true)

      expect(message).to include("nothing has been sent yet", "Postmark: smtp.postmarkapp.com, sending as hello@example.org", "verified")
      expect(message).not_to include("Do this now", "git add", "password manager", "bin/rails deploy:check",
                                     "After you deploy", "SMTP_ADDRESS")
    end

    it "keeps warnings and the SES sandbox step when brief" do
      message = text(brief: true, provider: "Amazon SES", warnings: [ "A warning to keep." ])

      expect(message).to include("A warning to keep.", "sandbox")
    end

    it "drops the key backup when it isn't a first run" do
      expect(text(first_run: false)).not_to include("password manager")
    end

    it "names only the files that changed, and numbers the steps in order" do
      message = text(changed_files: %w[config/deploy.yml], first_run: false)

      expect(message).to include("git add config/deploy.yml\n")
      expect(message.scan(/^\s+(\d+)\. /).flatten.map(&:to_i)).to eq((1..message.scan(/^\s+\d+\. /).size).to_a)
    end

    it "skips the commit step when nothing changed" do
      expect(text(changed_files: [], first_run: false)).not_to include("git add")
    end

    it "says so at the top when deploy.yml wasn't written" do
      message = text(deploy_written: false)

      expect(message.index("set the values at the end by hand")).to be < message.index("Do this now")
    end

    it "adds the SES sandbox step for SES alone" do
      expect(text(provider: "Amazon SES")).to include("production access", "sandbox")
      expect(text).not_to include("sandbox")
    end

    it "uses the seeded owner on the shared preset" do
      message = text(preset: "shared")

      expect(message).to include("TENANCY_OWNER_EMAIL")
      expect(message).not_to include("User.create!")
    end

    it "says to register under open sign-up, dropping the invite-only lines" do
      message = text(signup_mode: "open")

      expect(message).to include("Register")
      expect(message).not_to include("User.create!", "an address with no account")
    end

    it "warns about an exported key under the status lines" do
      message = text(master_key_set: true)

      expect(message.index("unset RAILS_MASTER_KEY")).to be < message.index("Do this now")
    end

    it "doesn't send a fork to deploy.yml for its preset, which production reads from .fork.yml" do
      expect(text(preset: "shared")).not_to include("WORKSPACE_ON_SIGNUP", "TENANCY_SHARED_WORKSPACE_SLUG")
    end

    it "warns when the sender's domain doesn't fit RAILS_HOST" do
      expect(text(rails_host: "app.acme.example", sender: "hi@other.example")).to include("doesn't match RAILS_HOST")
      expect(text(rails_host: "app.acme.example", sender: "hi@acme.example")).not_to include("doesn't match")
      expect(text(rails_host: "app.acme.example", sender: "Acme <hi@mail.app.acme.example>")).not_to include("doesn't match")
      expect(text(rails_host: nil, sender: "hi@other.example")).not_to include("doesn't match")
      expect(text(rails_host: "app.acme.example", sender: nil)).not_to include("doesn't match")
    end

    it "prints swap warnings under the status lines" do
      message = text(warnings: [ "A swap warning." ])

      expect(message.index("A swap warning.")).to be < message.index("Do this now")
    end

    it "leaves MAIL_FROM out of the platform values when no sender is set" do
      expect(text(sender: nil)).not_to include("MAIL_FROM=")
    end
  end
end
