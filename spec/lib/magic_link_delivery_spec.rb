require "rails_helper"

RSpec.describe MagicLinkDelivery do
  include ActiveJob::TestHelper

  around do |example|
    original = Rails.cache
    Rails.cache = ActiveSupport::Cache::MemoryStore.new
    example.run
  ensure
    Rails.cache = original
  end

  it "enqueues a sign-in link by default and returns true" do
    email = "reader@example.com"
    result = nil

    expect { result = described_class.deliver(email) }
      .to have_enqueued_mail(MagicLinkMailer, :sign_in_link)
    expect(result).to be(true)
  end

  it "enqueues a registration link when registration is true and returns true" do
    email = "reader@example.com"
    result = nil

    expect { result = described_class.deliver(email, registration: true) }
      .to have_enqueued_mail(MagicLinkMailer, :registration_link)
    expect(result).to be(true)
  end

  it "returns false and enqueues nothing once the recipient throttle refuses" do
    email = "reader@example.com"
    5.times { described_class.deliver(email) }
    result = nil

    expect { result = described_class.deliver(email) }
      .not_to have_enqueued_mail(MagicLinkMailer)
    expect(result).to be(false)
  end
end
