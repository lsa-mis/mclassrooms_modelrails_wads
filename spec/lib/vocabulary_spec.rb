require "rails_helper"
require "tmpdir"

RSpec.describe Vocabulary do
  after { described_class.reload! }

  def with_vocabulary_files
    Dir.mktmpdir do |dir|
      root = Pathname.new(dir)
      yield root.join("vocabulary.yml"), root.join("vocabulary.local.yml")
    end
  end

  def write_defaults(defaults)
    defaults.write(<<~YAML)
      workspace: { singular: "workspace", plural: "workspaces" }
      project:   { singular: "project",   plural: "projects" }
    YAML
  end

  it "derives the eight tokens from two stored forms per noun" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)

      tokens = described_class.reload!(defaults: defaults, override: override)

      expect(tokens).to eq(
        workspace: "workspace", workspaces: "workspaces", Workspace: "Workspace", Workspaces: "Workspaces",
        project: "project", projects: "projects", Project: "Project", Projects: "Projects"
      )
    end
  end

  it "lets a fork override any subset and keeps the template's defaults for the rest" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)
      override.write(%(workspace: { singular: "course", plural: "courses" }\n))

      tokens = described_class.reload!(defaults: defaults, override: override)

      expect(tokens.values_at(:workspace, :Workspaces, :project)).to eq([ "course", "Courses", "project" ])
    end
  end

  it "works with no override file at all" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)

      expect(described_class.reload!(defaults: defaults, override: override)[:workspace]).to eq("workspace")
    end
  end

  it "is frozen, so nothing request-scoped can mutate it" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)

      expect(described_class.reload!(defaults: defaults, override: override)).to be_frozen
    end
  end

  it "names the file when the DEFAULTS are malformed" do
    with_vocabulary_files do |defaults, override|
      defaults.write(<<~YAML)
        workspace: { singular: "", plural: "workspaces" }
        project:   { singular: "project", plural: "projects" }
      YAML

      expect { described_class.reload!(defaults: defaults, override: override) }
        .to raise_error(Vocabulary::InvalidVocabulary, /vocabulary\.yml.*workspace.*singular/)
    end
  end

  it "names the file and the noun when an override is malformed" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)
      override.write(%(workspace: "course"\n))

      expect { described_class.reload!(defaults: defaults, override: override) }
        .to raise_error(Vocabulary::InvalidVocabulary, /vocabulary\.local\.yml.*workspace.*singular/)
    end
  end

  it "names the file when its YAML is not a mapping" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)
      override.write("just a string\n")

      expect { described_class.reload!(defaults: defaults, override: override) }
        .to raise_error(Vocabulary::InvalidVocabulary, /vocabulary\.local\.yml: expected a mapping of nouns/)
    end
  end

  it "refuses a noun the template does not know" do
    with_vocabulary_files do |defaults, override|
      write_defaults(defaults)
      override.write(%(member: { singular: "student", plural: "students" }\n))

      expect { described_class.reload!(defaults: defaults, override: override) }
        .to raise_error(Vocabulary::InvalidVocabulary, /member/)
    end
  end

  it "loads the shipped defaults at boot" do
    # Whatever the host's real files say, not the template's literal words —
    # a renamed fork's shipped defaults are its own words, and the boot memo
    # must equal a fresh read of them either way.
    expect(described_class.tokens).to eq(described_class.reload!)
  end
end
