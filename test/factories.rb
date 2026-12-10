FactoryBot.define do
  factory :user do
    sequence(:email) { |n| "factory-user-#{n}@example.com" }
    password { "password" }
    password_confirmation { password }
  end

  factory :pet do
    user
    name { "こむぎ" }
    owner_call_name { "飼い主さん" }
  end

  factory :letter do
    pet
    content { "こむぎへの手紙" }
    status { "draft" }
  end

  factory :reply do
    letter
    content { "管理人からの手紙" }
  end
end
