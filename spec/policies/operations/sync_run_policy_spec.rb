require "rails_helper"

RSpec.describe Operations::SyncRunPolicy do
  {
    index?: [ true, false ],
    show?: [ true, false ],
    create?: [ true, false ],
    resume?: [ true, false ],
    update?: [ false, false ],
    destroy?: [ false, false ]
  }.each do |verb, (operator_expected, non_operator_expected)|
    it "answers #{verb.inspect} #{operator_expected} for an operator and #{non_operator_expected} for a non-operator" do
      operator = create(:user).tap { |u| Operatorship.grant!(user: u) }
      member = create(:user)
      sync_run = create(:sync_run)
      expect(described_class.new(operator, sync_run).public_send(verb)).to be(operator_expected)
      expect(described_class.new(member, sync_run).public_send(verb)).to be(non_operator_expected)
    end
  end
end
