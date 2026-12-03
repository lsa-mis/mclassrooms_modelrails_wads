# frozen_string_literal: true

module PasskeyCeremonyHelpers
  def register_passkey_for(user, client, nickname: "k")
    registration = Passkeys::RegisterCeremony.options(user: user)
    Passkeys::RegisterCeremony.verify(
      user: user, credential_params: client.create(challenge: registration.challenge), nickname: nickname
    )
  end

  def user_with_passkey
    user = create(:user)
    client = WebAuthn::FakeClient.new(Passkeys.origin)
    register_passkey_for(user, client)
    [ user, client ]
  end
end

RSpec.configure do |config|
  config.include PasskeyCeremonyHelpers
end
