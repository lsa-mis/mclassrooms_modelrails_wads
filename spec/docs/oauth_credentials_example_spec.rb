require "rails_helper"

RSpec.describe "OAuth credentials examples" do
  def omniauth_dug_paths
    Rails.root.join("config/initializers/omniauth.rb").read
      .scan(/credentials\.dig\(([^)]+)\)/).map { |(args)| args.scan(/:(\w+)/).flatten.map(&:to_sym) }
  end

  it "reads the paths it checks from the initializer" do
    expect(omniauth_dug_paths).to include(%i[oauth google client_id], %i[oauth github client_secret])
  end

  %w[app/docs/developer/local-development.md].each do |doc|
    it "#{doc} shows every credentials path the OmniAuth initializer reads" do
      example = Rails.root.join(doc).read.scan(/```yaml\n(.*?)```/m).flatten.find { |block| block.include?("client_id") }
      credentials = YAML.safe_load(example.to_s).to_h.deep_symbolize_keys

      missing = omniauth_dug_paths.reject { |path| credentials.dig(*path).present? }
      expect(missing).to be_empty, "#{doc}'s example lacks #{missing.map { |path| path.join('.') }.join(', ')}"
    end
  end
end
