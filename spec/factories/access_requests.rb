FactoryBot.define do
  factory :access_request do
    sequence(:email_address) { |n| "waiting#{n}@example.com" }
  end
end
