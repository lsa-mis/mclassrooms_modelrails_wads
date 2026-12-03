require "rails_helper"

RSpec.describe Operations::AccessRequestPolicy do
  # Values are read off app/policies/operations/access_request_policy.rb, not
  # derived from calling it, so a changed override shows up as a mismatch.
  {
    index?: [ true, false ],
    show?: [ false, false ],
    new?: [ true, false ],
    create?: [ true, false ],
    update?: [ false, false ],
    edit?: [ false, false ],
    destroy?: [ false, false ]
  }.each do |verb, (operator_expected, non_operator_expected)|
    it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
      operator = create(:user, :operator)
      member = create(:user)
      access_request = build(:access_request)

      expect(described_class.new(operator, access_request).public_send(verb)).to be(operator_expected)
      expect(described_class.new(member, access_request).public_send(verb)).to be(non_operator_expected)
    end
  end

  it "denies a nil user" do
    access_request = build(:access_request)

    expect(described_class.new(nil, access_request).create?).to be false
  end

  it "does not descend from ApplicationPolicy" do
    expect(described_class.ancestors).not_to include(ApplicationPolicy)
  end
end
