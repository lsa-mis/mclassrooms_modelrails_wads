require "rails_helper"

RSpec.describe CheckGravatarJob, type: :job do
  def stub_gravatar(status:)
    response = instance_double(Net::HTTPResponse, code: status)
    http = instance_double(Net::HTTP, head: response)
    allow(Net::HTTP).to receive(:start).and_yield(http)
    http
  end

  it "asks Gravatar about the hash of the user's email address" do
    user = create(:user)
    http = stub_gravatar(status: "200")

    described_class.new.perform(user)

    hash = Digest::SHA256.hexdigest(user.email_address)
    expect(http).to have_received(:head).with("/avatar/#{hash}?d=404")
  end

  it "updates has_gravatar to true when Gravatar exists" do
    user = create(:user)
    stub_gravatar(status: "200")

    described_class.new.perform(user)

    expect(user.reload.has_gravatar).to be true
  end

  it "updates has_gravatar to false when Gravatar does not exist" do
    user = create(:user, has_gravatar: true)
    http = stub_gravatar(status: "404")

    described_class.new.perform(user)

    expect(http).to have_received(:head)
    expect(user.reload.has_gravatar).to be false
  end

  it "does NOT change avatar_source" do
    user = create(:user, avatar_source: "initials")
    stub_gravatar(status: "200")

    described_class.new.perform(user)

    expect(user.reload.avatar_source).to eq("initials")
  end

  it "hashes the canonical form of an address the model handed over with stray case" do
    user = create(:user)
    allow(user).to receive(:email_address).and_return(" Mixed.Case@Example.COM ")
    http = stub_gravatar(status: "200")

    described_class.new.perform(user)

    hash = Digest::SHA256.hexdigest("mixed.case@example.com")
    expect(http).to have_received(:head).with("/avatar/#{hash}?d=404")
  end

  it "asks Gravatar over TLS with a bounded timeout" do
    user = create(:user)
    stub_gravatar(status: "200")

    described_class.new.perform(user)

    expect(Net::HTTP).to have_received(:start)
      .with("www.gravatar.com", 443, use_ssl: true, open_timeout: 5, read_timeout: 5)
  end

  it "records no Gravatar when the request fails" do
    user = create(:user, has_gravatar: true)
    allow(Net::HTTP).to receive(:start).and_raise(Net::OpenTimeout)

    described_class.new.perform(user)

    expect(user.reload.has_gravatar).to be false
  end

  it "stamps updated_at when it records the answer" do
    user = create(:user)
    user.update_columns(updated_at: 1.day.ago)
    stub_gravatar(status: "200")

    described_class.new.perform(user)

    expect(user.reload.updated_at).to be > 1.minute.ago
  end
end
