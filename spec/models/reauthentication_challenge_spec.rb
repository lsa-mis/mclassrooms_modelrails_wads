require "rails_helper"

RSpec.describe ReauthenticationChallenge, type: :model do
  describe ".issue_for / .consume" do
    it "consumes a valid code exactly once" do
      user = create(:user)
      code = described_class.issue_for(user)

      first = described_class.consume(user: user, code: code)
      second = described_class.consume(user: user, code: code)

      expect(first).to be(true)
      expect(second).to be(false)
    end

    it "rejects a wrong code without consuming the challenge" do
      user = create(:user)
      code = described_class.issue_for(user)

      wrong = described_class.consume(user: user, code: "000000")
      right = described_class.consume(user: user, code: code)

      expect(wrong).to be(false)
      expect(right).to be(true)
    end

    it "rejects an expired code" do
      user = create(:user)
      code = described_class.issue_for(user)
      described_class.where(user: user).update_all(expires_at: 1.second.ago)

      consumed = described_class.consume(user: user, code: code)

      expect(consumed).to be(false)
    end

    it "is bound to the issuing user" do
      user = create(:user)
      code = described_class.issue_for(user)
      other = create(:user)

      consumed = described_class.consume(user: other, code: code)

      expect(consumed).to be(false)
    end

    it "supersedes a prior unconsumed challenge" do
      user = create(:user)
      old_code = described_class.issue_for(user)
      described_class.issue_for(user)

      consumed = described_class.consume(user: user, code: old_code)

      expect(consumed).to be(false)
    end

    it "stores only a digest, never the plaintext code" do
      user = create(:user)

      code = described_class.issue_for(user)

      expect(described_class.where(user: user).pluck(:code_digest)).not_to include(code)
    end
  end

  describe ".pending_for?" do
    it "is false with no challenge at all" do
      user = create(:user)

      expect(described_class.pending_for?(user)).to be(false)
    end

    it "is true while an unconsumed code is still live" do
      user = create(:user)

      described_class.issue_for(user)

      expect(described_class.pending_for?(user)).to be(true)
    end

    it "is false once the code has expired" do
      user = create(:user)
      described_class.issue_for(user)

      travel(described_class::EXPIRY + 1.minute) do
        expect(described_class.pending_for?(user)).to be(false)
      end
    end

    it "is false once the code has been consumed" do
      user = create(:user)
      code = described_class.issue_for(user)

      described_class.consume(user: user, code: code)

      expect(described_class.pending_for?(user)).to be(false)
    end

    it "does not see another user's live code" do
      user = create(:user)

      described_class.issue_for(create(:user))

      expect(described_class.pending_for?(user)).to be(false)
    end
  end
end
