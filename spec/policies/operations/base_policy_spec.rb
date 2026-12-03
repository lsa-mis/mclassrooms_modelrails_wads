require "rails_helper"

RSpec.describe "Operations policies" do
  def granted_operator
    create(:user).tap { |u| Operatorship.grant!(user: u) }
  end

  describe Operations::WorkspacePolicy do
    # verb => [operator answer, non-operator answer], read off the policy file
    # rather than by calling it, so a changed override shows up as a mismatch.
    {
      index?: [ true, false ],
      show?: [ true, false ],
      new?: [ true, false ],
      create?: [ true, false ],
      update?: [ false, false ],
      edit?: [ false, false ],
      destroy?: [ false, false ],
      suspend?: [ true, false ],
      unsuspend?: [ true, false ]
    }.each do |verb, (operator_expected, non_operator_expected)|
      it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
        operator = granted_operator
        member = create(:user)
        workspace = create(:workspace)

        expect(described_class.new(operator, workspace).public_send(verb)).to be(operator_expected)
        expect(described_class.new(member, workspace).public_send(verb)).to be(non_operator_expected)
      end
    end

    it "denies a nil user" do
      workspace = create(:workspace)

      expect(described_class.new(nil, workspace).index?).to be false
    end

    it "does not read Current.workspace" do
      operator = granted_operator
      workspace = create(:workspace)
      # Spy on the reader: Current.workspace is nil here whether or not the policy
      # reads it, so only observing the call can fail.
      allow(Current).to receive(:workspace).and_call_original

      described_class.new(operator, workspace).show?

      expect(Current).not_to have_received(:workspace)
    end

    it "does not descend from ApplicationPolicy" do
      expect(described_class.ancestors).not_to include(ApplicationPolicy)
    end
  end

  describe Operations::UserPolicy do
    # The record is `member` throughout, so the non-operator rows have actor ==
    # record. Values are read off app/policies/operations/user_policy.rb.
    {
      index?: [ true, false ],
      show?: [ true, false ],
      new?: [ false, false ],
      create?: [ false, false ],
      update?: [ false, false ],
      edit?: [ false, false ],
      destroy?: [ false, false ],
      unlock?: [ true, false ],
      suspend?: [ true, false ],
      unsuspend?: [ true, false ]
    }.each do |verb, (operator_expected, non_operator_expected)|
      it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
        operator = granted_operator
        member = create(:user)

        expect(described_class.new(operator, member).public_send(verb)).to be(operator_expected)
        expect(described_class.new(member, member).public_send(verb)).to be(non_operator_expected)
      end
    end

    it "refuses to suspend another operator's record" do
      operator = granted_operator
      other_operator = create(:user, :operator)

      expect(described_class.new(operator, other_operator).suspend?).to be false
    end

    it "refuses to let an operator suspend themself" do
      operator = granted_operator

      expect(described_class.new(operator, operator).suspend?).to be false
    end
  end

  describe Operations::ActivityLogPolicy do
    # The feed is read-only: index? is the one predicate that opens, the
    # rest are refused for everyone (app/policies/operations/activity_log_policy.rb).
    {
      index?: [ true, false ],
      show?: [ false, false ],
      create?: [ false, false ],
      new?: [ false, false ],
      update?: [ false, false ],
      edit?: [ false, false ],
      destroy?: [ false, false ]
    }.each do |verb, (operator_expected, non_operator_expected)|
      it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
        operator = granted_operator
        member = create(:user)

        expect(described_class.new(operator, ActivityLog).public_send(verb)).to be(operator_expected)
        expect(described_class.new(member, ActivityLog).public_send(verb)).to be(non_operator_expected)
      end
    end
  end

  describe Operations::OperatorshipPolicy do
    # The record is unsaved: every predicate answers from the actor's operator?
    # status alone (app/policies/operations/operatorship_policy.rb).
    {
      index?: [ true, false ],
      show?: [ false, false ],
      new?: [ true, false ],
      create?: [ true, false ],
      update?: [ false, false ],
      edit?: [ false, false ],
      destroy?: [ true, false ]
    }.each do |verb, (operator_expected, non_operator_expected)|
      it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
        operator = granted_operator
        member = create(:user)

        expect(described_class.new(operator, Operatorship.new).public_send(verb)).to be(operator_expected)
        expect(described_class.new(member, Operatorship.new).public_send(verb)).to be(non_operator_expected)
      end
    end
  end
end
