require "rails_helper"
require "prism"

RSpec.describe "Specs set up inside the example" do
  def memoized_setup = %i[let let! subject subject!]
  def setup_hooks = %i[before prepend_before append_before around]
  def builders = %i[create create_list create_pair build build_list build_stubbed login_as]
  def record_writers = %i[create create! find_or_create_by find_or_create_by! insert insert! insert_all insert_all!]
  def once_scopes = %i[all context suite]

  def builds_record?(call)
    return record_writers.include?(call.name) if call.receiver

    builders.include?(call.name) || call.name.start_with?("sign_in")
  end

  def nodes_in(node)
    stack = [ node ]
    until stack.empty?
      current = stack.pop
      stack.concat(current.compact_child_nodes)
      yield current
    end
  end

  def assigns_ivar?(node) = node.is_a?(Prism::InstanceVariableWriteNode) || node.is_a?(Prism::InstanceVariableOrWriteNode)

  def once_scope?(hook)
    first = hook.arguments&.arguments&.first
    first.is_a?(Prism::SymbolNode) && once_scopes.include?(first.unescaped.to_sym)
  end

  def violations_in(path, source = File.read(path))
    found = []
    nodes_in(Prism.parse(source).value) do |node|
      next unless node.is_a?(Prism::CallNode)

      if node.receiver.nil? && memoized_setup.include?(node.name) && (node.block || node.arguments)
        found << "#{path}:#{node.location.start_line} #{node.name} memoizes setup"
      elsif setup_hooks.include?(node.name) && node.block&.body
        nodes_in(node.block.body) do |inner|
          if inner.is_a?(Prism::CallNode) && builds_record?(inner)
            found << "#{path}:#{inner.location.start_line} #{node.name} hook calls #{inner.name}"
          elsif assigns_ivar?(inner) && node.name != :around && !once_scope?(node)
            found << "#{path}:#{inner.location.start_line} #{node.name} hook assigns #{inner.name}"
          end
        end
      end
    end
    found
  end

  def spec_paths = Dir[Rails.root.join("spec/**/*_spec.rb"), Rails.root.join("spec/support/**/*.rb")].sort

  def relative(path) = path.to_s.delete_prefix("#{Rails.root}/")

  it "scans the whole spec tree (floor)" do
    expect(spec_paths.size).to be > 700
  end

  it "has no let, let!, subject or subject! anywhere", :template_only do
    offenders = spec_paths.flat_map { |path| violations_in(relative(path)) }.grep(/memoizes setup/)

    expect(offenders).to be_empty,
      "memoized setup is banned; build the object in the example, or call a helper method:\n  #{offenders.join("\n  ")}"
  end

  it "has no setup hook that builds a record, signs in, or assigns an instance variable", :template_only do
    offenders = spec_paths.flat_map { |path| violations_in(relative(path)) }.grep(/hook/)

    expect(offenders).to be_empty,
      "a before hook may only prepare the environment; move this setup into each example " \
      "(a before(:all) and an around hook may hold instance variables for a process or tmpdir they tear down):\n  #{offenders.join("\n  ")}"
  end

  it "flags each banned form in planted source (positive control)" do
    planted = <<~RUBY
      RSpec.describe "planted" do
        let(:user) { create(:user) }
        let!(:project) { build(:project) }
        subject { described_class.new }
        before { sign_in_as(user) }
        before { @record = Workspace.create!(name: "x") }
        around { |example| @dir = "kept"; create(:user); example.run }
        before(:all) { @tmp = "kept" }
        before { allow(Rails).to receive(:env).and_return("test") }
      end
    RUBY

    found = violations_in("spec/planted_spec.rb", planted)

    expect(found.grep(/let|subject/).size).to eq(3)
    expect(found.grep(/hook calls/).map { |line| line[/calls ([\w!]+)/, 1] }).to contain_exactly("sign_in_as", "create!", "create")
    expect(found.grep(/hook assigns/).size).to eq(1)
    expect(found.grep(/tmp|Rails/)).to be_empty
  end
end
