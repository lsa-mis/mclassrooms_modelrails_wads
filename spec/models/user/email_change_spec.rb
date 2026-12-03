require "rails_helper"

# The email-change state machine is a PORO nested under User; the pending
# fields and their validations stay on the record. A real class with an
# initializer, so the describe names it (unlike the concern traits).
RSpec.describe User::EmailChange, type: :model do
  describe "#initiate!" do
    it "sets pending fields" do
      user = create(:user)

      result = described_class.new(user).initiate!("new@example.com")

      expect(result).to be true
      expect(user.reload.pending_email).to eq("new@example.com")
      expect(user.pending_email_token).to be_present
      expect(user.pending_email_sent_at).to be_present
    end

    it "returns false when email format is invalid" do
      user = create(:user)

      result = described_class.new(user).initiate!("notanemail")

      expect(result).to be false
      expect(user.reload.pending_email).to be_nil
    end

    it "returns false when email is already taken" do
      user = create(:user)
      create(:user, email_address: "taken@example.com")

      result = described_class.new(user).initiate!("taken@example.com")

      expect(result).to be false
      expect(user.reload.pending_email).to be_nil
    end

    it "returns false when email is same as current" do
      user = create(:user)

      result = described_class.new(user).initiate!(user.email_address)

      expect(result).to be false
    end

    it "overwrites previous pending change" do
      user = create(:user)
      described_class.new(user).initiate!("first@example.com")

      described_class.new(user).initiate!("second@example.com")

      expect(user.reload.pending_email).to eq("second@example.com")
    end

    it "works for a passwordless user (SEC-2b: no password required)" do
      oauth_user = create(:user, :passwordless)

      result = described_class.new(oauth_user).initiate!("new@example.com")

      expect(result).to be true
      expect(oauth_user.reload.pending_email).to eq("new@example.com")
    end

    it "normalizes the pending email" do
      user = create(:user)

      described_class.new(user).initiate!("  NEW@EXAMPLE.COM  ")

      expect(user.reload.pending_email).to eq("new@example.com")
    end
  end

  describe "#confirm!" do
    def user_with_pending_change(*traits)
      user = create(:user, *traits)
      described_class.new(user).initiate!("new@example.com")
      user.reload
    end

    it "updates email_address with valid token" do
      user = user_with_pending_change(:unverified_email)
      token = user.pending_email_token

      result = described_class.new(user).confirm!(token)

      expect(result).to be true
      expect(user.reload.email_address).to eq("new@example.com")
    end

    # #903: the email row's uid is the user's id, so an address change leaves it alone.
    it "leaves the email Authentication uid alone" do
      user = user_with_pending_change(:unverified_email)
      email_auth = user.authentications.email.first
      token = user.pending_email_token

      expect { described_class.new(user).confirm!(token) }
        .not_to change { email_auth.reload.uid }

      # Also the id itself, so an unchanged-but-wrong value cannot pass.
      expect(email_auth.uid).to eq(user.id.to_s)
    end

    # The production-common confirmer: a magic-link signup holding the
    # VERIFIED email row (its own sibling context above pins the pending case).
    context "when the email authentication is verified" do
      # The link is mailed to pending_email, so the new mailbox is proven and verified_at survives.
      it "carries verification to the address the user just proved" do
        user = user_with_pending_change
        verified_at_before = user.authentications.email.sole.verified_at
        uid_before = user.authentications.email.sole.uid
        token = user.pending_email_token

        result = described_class.new(user).confirm!(token)

        expect(result).to be true
        auth = user.authentications.email.sole
        expect(auth.uid).to eq(uid_before)
        expect(auth.verified_at).to eq(verified_at_before)
        # Meaningful only while the email row is the sole auth: can_invite? counts
        # verified rows across all providers, so don't add an OAuth row here.
        expect(user.reload.can_invite?).to be(true)
      end
    end

    it "does not touch OAuth authentications" do
      user = user_with_pending_change(:unverified_email)
      oauth_auth = create(:authentication, :google, :verified, user: user)
      oauth_uid = oauth_auth.uid
      token = user.pending_email_token

      described_class.new(user).confirm!(token)

      expect(oauth_auth.reload.uid).to eq(oauth_uid)
    end

    it "clears pending fields" do
      user = user_with_pending_change(:unverified_email)
      token = user.pending_email_token

      described_class.new(user).confirm!(token)

      user.reload
      expect(user.pending_email).to be_nil
      expect(user.pending_email_token).to be_nil
      expect(user.pending_email_sent_at).to be_nil
    end

    it "returns false for expired token" do
      user = user_with_pending_change(:unverified_email)
      user.update!(pending_email_sent_at: 25.hours.ago)

      result = described_class.new(user).confirm!(user.pending_email_token)

      expect(result).to be false
      expect(user.reload.email_address).not_to eq("new@example.com")
    end

    it "returns false for wrong token" do
      user = user_with_pending_change(:unverified_email)

      result = described_class.new(user).confirm!("wrong-token")

      expect(result).to be false
    end

    it "returns false for nil token" do
      user = user_with_pending_change(:unverified_email)

      result = described_class.new(user).confirm!(nil)

      expect(result).to be false
    end
  end

  describe "#cancel!" do
    it "clears all pending fields" do
      user = create(:user)
      described_class.new(user).initiate!("new@example.com")

      described_class.new(user).cancel!

      user.reload
      expect(user.pending_email).to be_nil
      expect(user.pending_email_token).to be_nil
      expect(user.pending_email_sent_at).to be_nil
    end
  end

  describe "#valid_token?" do
    it "returns true for fresh token" do
      user = create(:user)

      described_class.new(user).initiate!("new@example.com")

      expect(described_class.new(user).valid_token?).to be true
    end

    it "returns false for expired token" do
      user = create(:user)
      described_class.new(user).initiate!("new@example.com")

      user.update!(pending_email_sent_at: 25.hours.ago)

      expect(described_class.new(user).valid_token?).to be false
    end

    it "returns false when no token" do
      user = create(:user)

      expect(described_class.new(user).valid_token?).to be false
    end
  end
end
