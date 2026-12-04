require "rails_helper"

RSpec.describe "config/initializers/signup.rb" do
  def signup = Rails.configuration.x.signup

  def code_of_conduct = Rails.configuration.x.code_of_conduct

  def load_initializer(mode:, access_requests:)
    allow(signup).to receive(:mode).and_return(mode)
    allow(signup).to receive(:access_requests).and_return(access_requests)
    load Rails.root.join("config/initializers/signup.rb")
  end

  def load_with_code_of_conduct(value)
    allow(code_of_conduct).to receive(:required).and_return(value)
    allow(code_of_conduct).to receive(:required=)
    load_initializer(mode: :invite_only, access_requests: false)
  end

  def date_the_code_of_conduct(revised_on)
    allow(I18n).to receive(:t).and_call_original
    allow(I18n).to receive(:t).with("code_of_conduct.revised_on").and_return(revised_on)
  end

  it "refuses access requests under open sign-up" do
    expect { load_initializer(mode: :open, access_requests: true) }
      .to raise_error(/ACCESS_REQUESTS=on requires SIGNUP_MODE=invite_only/)
  end

  it "accepts access requests under invite-only sign-up" do
    expect { load_initializer(mode: :invite_only, access_requests: true) }.not_to raise_error
  end

  it "accepts open sign-up with access requests off" do
    expect { load_initializer(mode: :open, access_requests: false) }.not_to raise_error
  end

  describe "the ACCESS_REQUESTS value, as deploy.yml delivers it" do
    it "enables for a bare YAML on, which arrives as \"true\"" do
      allow(signup).to receive(:access_requests=)

      load_initializer(mode: :invite_only, access_requests: "true")

      expect(signup).to have_received(:access_requests=).with(true)
    end

    it "enables for on in any case" do
      allow(signup).to receive(:access_requests=)

      load_initializer(mode: :invite_only, access_requests: "ON")

      expect(signup).to have_received(:access_requests=).with(true)
    end

    [ "off", "False", "" ].each do |value|
      it "disables for #{value.inspect}" do
        allow(signup).to receive(:access_requests=)

        load_initializer(mode: :open, access_requests: value)

        expect(signup).to have_received(:access_requests=).with(false)
      end
    end

    it "refuses any other value at boot, naming the accepted ones" do
      expect { load_initializer(mode: :invite_only, access_requests: "maybe") }
        .to raise_error(/Invalid ACCESS_REQUESTS: "maybe".*on, true, off, false/)
    end
  end

  describe "the CODE_OF_CONDUCT value, as deploy.yml delivers it" do
    [ "ON", "true" ].each do |value|
      it "requires agreement for #{value.inspect}" do
        load_with_code_of_conduct(value)

        expect(code_of_conduct).to have_received(:required=).with(true)
      end
    end

    [ "off", "False", "" ].each do |value|
      it "does not require it for #{value.inspect}" do
        load_with_code_of_conduct(value)

        expect(code_of_conduct).to have_received(:required=).with(false)
      end
    end

    it "refuses any other value at boot, naming the accepted ones" do
      expect { load_with_code_of_conduct("maybe") }
        .to raise_error(/Invalid CODE_OF_CONDUCT: "maybe".*on, true, off, false/)
    end

    [ "soon", "" ].each do |revised_on|
      it "refuses to boot with the setting on when revised_on is #{revised_on.inspect}" do
        date_the_code_of_conduct(revised_on)

        expect { load_with_code_of_conduct("on") }.to raise_error(/code_of_conduct\.revised_on.*date/)
      end
    end

    it "boots with the setting off whatever the date says" do
      date_the_code_of_conduct("soon")

      expect { load_with_code_of_conduct("off") }.not_to raise_error
    end
  end
end
