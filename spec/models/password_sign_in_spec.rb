require "rails_helper"

RSpec.describe PasswordSignIn, type: :model do
  def attempt(email:, password:)
    described_class.new(email_address: email, password: password)
  end

  it "returns the user for the right password" do
    user = create(:user, password: "SecureP@ssw0rd123!")
    sign_in = attempt(email: user.email_address, password: "SecureP@ssw0rd123!")

    signed_in = sign_in.user

    expect(signed_in).to eq(user)
  end

  it "returns no user for a wrong password, carries the generic error, and counts the attempt" do
    user = create(:user)
    sign_in = attempt(email: user.email_address, password: "wrongpassword")

    signed_in = sign_in.user

    expect(signed_in).to be_nil
    expect(sign_in.errors.full_messages).to eq([ I18n.t("sessions.create.failure") ])
    expect(user.reload.failed_login_attempts).to eq(1)
  end

  it "gives an unknown address exactly the error a wrong password gets" do
    user = create(:user)
    unknown = attempt(email: "ghost@example.com", password: "anything")
    wrong = attempt(email: user.email_address, password: "wrongpassword")

    unknown.user
    wrong.user

    expect(unknown.errors.full_messages).to eq(wrong.errors.full_messages)
  end

  it "hashes a password for an unknown address, so it takes as long as a wrong one" do
    allow(BCrypt::Password).to receive(:create).and_call_original

    attempt(email: "ghost@example.com", password: "anything").user

    expect(BCrypt::Password).to have_received(:create)
  end

  it "hashes for an account without a password too, so a passwordless account answers no faster than a missing one" do
    user = create(:user)
    user.update_column(:password_digest, nil)
    allow(BCrypt::Password).to receive(:create).and_call_original

    signed_in = attempt(email: user.email_address, password: "anything").user

    expect(signed_in).to be_nil
    expect(BCrypt::Password).to have_received(:create)
  end

  it "refuses a locked account even with the right password, with the same error, and leaves the count alone" do
    user = create(:user, password: "SecureP@ssw0rd123!")
    5.times { user.register_failed_login! }
    sign_in = attempt(email: user.email_address, password: "SecureP@ssw0rd123!")

    signed_in = sign_in.user

    expect(signed_in).to be_nil
    expect(sign_in.errors.full_messages).to eq([ I18n.t("sessions.create.failure") ])
    expect(user.reload.failed_login_attempts).to eq(5)
  end

  it "checks the password of a locked account anyway, so a lock answers no faster than a wrong password" do
    user = create(:user)
    5.times { user.register_failed_login! }
    locked = User.find(user.id)
    allow(User).to receive(:find_by).and_return(locked)
    allow(locked).to receive(:authenticate).and_call_original

    attempt(email: locked.email_address, password: "wrongpassword").user

    expect(locked).to have_received(:authenticate).with("wrongpassword")
  end

  it "does not count a blank password as an attempt" do
    user = create(:user)
    sign_in = attempt(email: user.email_address, password: "")

    signed_in = sign_in.user

    expect(signed_in).to be_nil
    expect(sign_in.errors.full_messages).to eq([ I18n.t("sessions.create.failure") ])
    expect(user.reload.failed_login_attempts).to eq(0)
  end
end
